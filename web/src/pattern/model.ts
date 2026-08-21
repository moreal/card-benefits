/**
 * Usage-pattern model: a list of spend items with amounts, monthly counts and
 * behaviour toggles, plus analysis settings. `toScenario` projects a pattern
 * onto the engine's Scenario DSL — the only place the two vocabularies meet.
 * Everything here is pure and unit-tested; the engine decides the money.
 */
import type { CardRef, Demand, Money, Scenario } from "../types";
import {
  CARD_META,
  DEFAULT_CARDS,
  type ItemTemplate,
  type Preset,
  PRESETS,
  TEMPLATE_BY_KIND,
  type Toggle,
} from "./catalog";

export interface PatternItem {
  id: string;
  kind: string;
  /** Monthly total in the template's currency (KRW or USD). */
  amount: number;
  /** Purchases per month (the total is split evenly). */
  count: number;
  toggles: Partial<Record<Toggle, boolean>>;
  enabled: boolean;
  /** Optional day override (presets mirroring fixtures). */
  dayOfMonth?: number;
}

export interface PatternSettings {
  months: number;
  /** YYYY-MM of the first analysed month. */
  startMonth: string;
  feeMode: "acquisition" | "existing_portfolio";
  fxRate: number;
  /** KRW per Korean Air mile (Air One valuation assumption). */
  mileValue: number;
  /** KRW per Hyundai M포인트 (ZERO Edition3 포인트형 valuation assumption). */
  mpointValue: number;
  /** 기준유가 (KRW per liter) assumed for Hi-Point's 주유 60P/ℓ accrual. */
  fuelPrice: number;
  cards: string[];
}

export interface Pattern {
  version: 1;
  presetId: string | null;
  items: PatternItem[];
  settings: PatternSettings;
}

/** Days across which several purchases of one item are spread (day 1 → 28). */
export const SPREAD_DAYS = 27;
export const NIGHT_TIME = "22:00";
export const WEEKEND_DAY = "saturday";

export function nextMonthKey(now: Date): string {
  const y = now.getFullYear();
  const m = now.getMonth() + 1; // 1-based
  const ny = m === 12 ? y + 1 : y;
  const nm = m === 12 ? 1 : m + 1;
  return `${ny}-${String(nm).padStart(2, "0")}`;
}

export function defaultSettings(now: Date = new Date()): PatternSettings {
  return {
    months: 12,
    startMonth: nextMonthKey(now),
    feeMode: "acquisition",
    fxRate: 1350,
    mileValue: 15,
    mpointValue: 1,
    fuelPrice: 1700,
    cards: [...DEFAULT_CARDS],
  };
}

export function templateOf(item: PatternItem): ItemTemplate {
  const t = TEMPLATE_BY_KIND[item.kind];
  if (!t) throw new Error(`unknown pattern item kind: ${item.kind}`);
  return t;
}

/** A fresh item from a template; ids stay unique within the pattern. */
export function newItem(
  kind: string,
  existing: PatternItem[],
  overrides: Partial<PatternItem> = {},
): PatternItem {
  const t = TEMPLATE_BY_KIND[kind];
  if (!t) throw new Error(`unknown pattern item kind: ${kind}`);
  const taken = new Set(existing.map((i) => i.id));
  let id = kind;
  for (let n = 2; taken.has(id); n++) id = `${kind}-${n}`;
  return {
    id,
    kind,
    amount: t.defaultAmount,
    count: t.defaultCount,
    toggles: {},
    enabled: true,
    ...overrides,
  };
}

export function patternFromPreset(
  preset: Preset,
  base: PatternSettings,
): Pattern {
  const items: PatternItem[] = [];
  for (const p of preset.items) {
    const toggles: Partial<Record<Toggle, boolean>> = {};
    for (const tg of p.toggles ?? []) toggles[tg] = true;
    const t = TEMPLATE_BY_KIND[p.kind];
    items.push(
      newItem(p.kind, items, {
        amount: p.amount,
        count: p.count ?? t?.defaultCount ?? 1,
        toggles,
        ...(p.dayOfMonth !== undefined ? { dayOfMonth: p.dayOfMonth } : {}),
      }),
    );
  }
  return {
    version: 1,
    presetId: preset.id,
    items,
    settings: {
      ...base,
      months: preset.months ?? base.months,
      feeMode: preset.feeMode ?? base.feeMode,
    },
  };
}

export function defaultPattern(now: Date = new Date()): Pattern {
  const preset = PRESETS[0];
  const settings = defaultSettings(now);
  if (!preset) return { version: 1, presetId: null, items: [], settings };
  return patternFromPreset(preset, settings);
}

/** Item label with a running number when a kind appears more than once. */
export function itemLabel(item: PatternItem, all: PatternItem[]): string {
  const t = templateOf(item);
  const same = all.filter((i) => i.kind === item.kind);
  if (same.length <= 1) return t.label;
  return `${t.label} #${same.indexOf(item) + 1}`;
}

/** Monthly KRW-equivalent of one item (USD via the pattern's quote). */
export function itemMonthlyKrw(item: PatternItem, fxRate: number): number {
  const t = templateOf(item);
  return t.currency === "USD" ? item.amount * fxRate : item.amount;
}

export function monthlyTotalKrw(p: Pattern): number {
  return p.items
    .filter((i) => i.enabled)
    .reduce((s, i) => s + itemMonthlyKrw(i, p.settings.fxRate), 0);
}

function money(currency: "KRW" | "USD", amount: number): Money {
  return { [currency]: amount };
}

/** Round USD to cents so the engine's minor-unit arithmetic sees a clean amount. */
export function usdFor(krw: number, fxRate: number): number {
  if (fxRate <= 0) return 0;
  return Math.round((krw / fxRate) * 100) / 100;
}

/** Project one item onto a Scenario demand. */
export function itemToDemand(
  item: PatternItem,
  all: PatternItem[],
  settings: PatternSettings,
): Demand {
  const t = templateOf(item);
  const count = Math.max(1, Math.floor(item.count));
  const on = (tg: Toggle) => t.toggles.includes(tg) && !!item.toggles[tg];
  const attributes = [...(t.attributes ?? [])];
  if (on("autopay")) {
    if (!attributes.includes("autopay")) attributes.push("autopay");
    if (!attributes.includes("recurring")) attributes.push("recurring");
  }
  if (on("immediate") && !attributes.includes("immediate_paid")) {
    attributes.push("immediate_paid");
  }
  const channel = on("kbpay")
    ? "kb_pay"
    : on("solpay")
      ? "sol_pay"
      : (t.channel ?? "direct_card");
  const timeOfDay = on("night") ? NIGHT_TIME : (t.timeOfDay ?? "12:00");
  const geography = t.geography ?? "domestic";
  const amountValue =
    t.currency === "USD"
      ? Math.round(item.amount * 100) / 100
      : Math.round(item.amount);
  const usd = on("usd");
  const alternatives = usd
    ? [
        {
          id: `${item.id}-krw`,
          geography: "domestic",
          amount: money("KRW", amountValue),
          default: false,
        },
        {
          id: `${item.id}-usd`,
          geography: "overseas",
          amount: money("USD", usdFor(amountValue, settings.fxRate)),
          default: true,
        },
      ]
    : [];
  return {
    id: item.id,
    display_name: itemLabel(item, all),
    recurrence: "monthly",
    day_of_month: item.dayOfMonth ?? t.dayOfMonth,
    time_of_day: timeOfDay,
    weekday: on("weekend") ? WEEKEND_DAY : null,
    amount: money(t.currency, amountValue),
    merchant: t.merchant,
    category: t.category ?? null,
    channel,
    geography,
    attributes,
    alternatives,
    card: null,
    flexibility: {
      batching: {
        allowed: false,
        current_batches: count,
        min_batches: count,
        max_batches: count,
      },
      date_window: { days: count > 1 ? SPREAD_DAYS : 0 },
      card_assignment: { allowed: false },
    },
  };
}

/** The Scenario the engine evaluates for a pattern (baseline behaviour only). */
export function toScenario(p: Pattern): Scenario {
  const enabled = p.items.filter((i) => i.enabled);
  const s = p.settings;
  return {
    scenario_version: 1,
    id: null,
    description: "usage-pattern editor",
    horizon: { start_month: s.startMonth, months: Math.max(1, s.months) },
    warmup_months: 1,
    posting_lag_days: 2,
    prior_metrics: {},
    fx_quotes: [
      {
        base: "USD",
        quote: "KRW",
        rate: s.fxRate,
        source: "user",
        snapshot_id: null,
      },
    ],
    fee_mode: s.feeMode,
    card_anniversary: null,
    cards_owned: [],
    cards_considered: [...s.cards],
    fixed_demands: enabled.map((i) => itemToDemand(i, enabled, s)),
    flexible_demands: [],
  };
}

/** Card references with the assumptions the catalog needs for this pattern. */
export function patternCardRefs(p: Pattern): CardRef[] {
  return p.settings.cards.map((id) => {
    const as = CARD_META[id]?.assumptions(p.settings) ?? [];
    return as.length ? { card_id: id, assumptions: as } : id;
  });
}

// ── share links ────────────────────────────────────────────────────────

/** URL-safe base64 of the pattern JSON, for share links (#/pattern?p=…). */
export function encodePatternParam(p: Pattern): string {
  const bytes = new TextEncoder().encode(JSON.stringify(p));
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Decodes a share-link parameter; null on any malformed input. */
export function decodePatternParam(s: string): Pattern | null {
  try {
    const b64 = s.replace(/-/g, "+").replace(/_/g, "/");
    const bin = atob(b64);
    const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
    const parsed: unknown = JSON.parse(new TextDecoder().decode(bytes));
    if (!parsed || typeof parsed !== "object") return null;
    return normalizePattern(parsed);
  } catch {
    return null;
  }
}

// ── pure state transitions (used by the controller) ────────────────────

export function updateItem(
  p: Pattern,
  id: string,
  patch: Partial<PatternItem>,
): Pattern {
  return {
    ...p,
    presetId: null,
    items: p.items.map((i) => (i.id === id ? { ...i, ...patch } : i)),
  };
}

export function setToggle(
  p: Pattern,
  id: string,
  toggle: Toggle,
  on: boolean,
): Pattern {
  // SOL페이 and KB Pay are both payment channels: turning one on clears the other.
  const counterpart: Partial<Record<Toggle, Toggle>> = {
    solpay: "kbpay",
    kbpay: "solpay",
  };
  const other = on ? counterpart[toggle] : undefined;
  return {
    ...p,
    presetId: null,
    items: p.items.map((i) =>
      i.id === id
        ? {
            ...i,
            toggles: {
              ...i.toggles,
              [toggle]: on,
              ...(other ? { [other]: false } : {}),
            },
          }
        : i,
    ),
  };
}

export function addItem(p: Pattern, kind: string): Pattern {
  return { ...p, presetId: null, items: [...p.items, newItem(kind, p.items)] };
}

export function removeItem(p: Pattern, id: string): Pattern {
  return { ...p, presetId: null, items: p.items.filter((i) => i.id !== id) };
}

export function updateSettings(
  p: Pattern,
  patch: Partial<PatternSettings>,
): Pattern {
  return { ...p, settings: { ...p.settings, ...patch } };
}

/** Sanitise a stored pattern (unknown kinds dropped, numbers clamped). */
export function normalizePattern(
  raw: unknown,
  now: Date = new Date(),
): Pattern {
  const fallback = defaultPattern(now);
  if (!raw || typeof raw !== "object") return fallback;
  const r = raw as Partial<Pattern>;
  const items = Array.isArray(r.items)
    ? r.items
        .filter(
          (i): i is PatternItem =>
            !!i &&
            typeof i === "object" &&
            typeof i.id === "string" &&
            typeof i.kind === "string" &&
            !!TEMPLATE_BY_KIND[i.kind],
        )
        .map((i) => ({
          id: i.id,
          kind: i.kind,
          amount: Math.max(0, Number(i.amount) || 0),
          count: Math.max(1, Math.floor(Number(i.count) || 1)),
          toggles: i.toggles && typeof i.toggles === "object" ? i.toggles : {},
          enabled: i.enabled !== false,
          ...(typeof i.dayOfMonth === "number"
            ? { dayOfMonth: i.dayOfMonth }
            : {}),
        }))
    : fallback.items;
  const s = (r.settings ?? {}) as Partial<PatternSettings>;
  const cards = Array.isArray(s.cards)
    ? s.cards.filter(
        (c): c is string => typeof c === "string" && !!CARD_META[c],
      )
    : fallback.settings.cards;
  return {
    version: 1,
    presetId: typeof r.presetId === "string" ? r.presetId : null,
    items,
    settings: {
      months: Math.min(36, Math.max(1, Math.floor(Number(s.months) || 12))),
      startMonth: /^\d{4}-\d{2}$/.test(String(s.startMonth ?? ""))
        ? String(s.startMonth)
        : fallback.settings.startMonth,
      feeMode:
        s.feeMode === "existing_portfolio"
          ? "existing_portfolio"
          : "acquisition",
      fxRate:
        Number(s.fxRate) > 0 ? Number(s.fxRate) : fallback.settings.fxRate,
      mileValue:
        s.mileValue !== undefined && Number(s.mileValue) >= 0
          ? Number(s.mileValue)
          : fallback.settings.mileValue,
      mpointValue:
        s.mpointValue !== undefined && Number(s.mpointValue) >= 0
          ? Number(s.mpointValue)
          : fallback.settings.mpointValue,
      fuelPrice:
        s.fuelPrice !== undefined && Number(s.fuelPrice) > 0
          ? Number(s.fuelPrice)
          : fallback.settings.fuelPrice,
      cards: cards.length ? cards : fallback.settings.cards,
    },
  };
}
