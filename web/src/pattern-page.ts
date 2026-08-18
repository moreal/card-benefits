/**
 * Controller for the usage-pattern page: owns the pattern state, wires the
 * editor's data-* controls, debounces engine calls, and re-renders results.
 */
import { api } from "./api";
import { escapeHtml } from "./format";
import { itemMatrix, summarizeCards } from "./pattern/analyze";
import { PRESETS, TEMPLATE_BY_KIND, type Toggle } from "./pattern/catalog";
import { amountLabel, won } from "./pattern/format";
import {
  addItem,
  defaultSettings,
  itemMonthlyKrw,
  monthlyTotalKrw,
  normalizePattern,
  patternCardRefs,
  patternFromPreset,
  removeItem,
  setToggle,
  templateOf,
  toScenario,
  updateItem,
  updateSettings,
  type Pattern,
} from "./pattern/model";
import { saveState, type AppState } from "./state";
import type {
  CardDetail,
  CardSummary,
  ComparisonResult,
  RangeResult,
} from "./types";
import {
  itemSummary,
  renderEditor,
  renderPatternPage,
  renderPresets,
  renderResults,
  type ResultsViewModel,
} from "./views/pattern";

const KEY = "card-benefits.pattern.v1";
const DEBOUNCE_MS = 300;

export function loadPattern(): Pattern {
  try {
    const raw = localStorage.getItem(KEY);
    if (raw) return normalizePattern(JSON.parse(raw));
  } catch {
    /* ignore */
  }
  return normalizePattern(null);
}

export function savePattern(p: Pattern): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(p));
  } catch {
    /* ignore */
  }
}

interface PageState {
  pattern: Pattern;
  cards: CardSummary[];
  details: Record<string, CardDetail>;
  comparison: ComparisonResult | null;
  error: string | null;
  stale: boolean;
  requestSeq: number;
  sensitivityItemId: string | null;
  sensitivity: RangeResult | null;
  sensitivityBusy: boolean;
}

export async function mountPatternPage(
  root: HTMLElement,
  appState: AppState,
  cards: CardSummary[],
): Promise<void> {
  const st: PageState = {
    pattern: loadPattern(),
    cards,
    details: {},
    comparison: null,
    error: null,
    stale: true,
    requestSeq: 0,
    sensitivityItemId: null,
    sensitivity: null,
    sensitivityBusy: false,
  };
  root.innerHTML = renderPatternPage({ pattern: st.pattern, cards });
  const editor = root.querySelector<HTMLElement>("[data-editor]")!;
  const results = root.querySelector<HTMLElement>("[data-results]")!;
  const head = root.querySelector<HTMLElement>(".pattern-head")!;

  let timer: number | undefined;
  const scheduleCompare = () => {
    st.stale = true;
    st.sensitivity = null;
    const status = results.querySelector<HTMLElement>("[data-status]");
    if (status) {
      status.textContent = "다시 계산 중…";
      status.classList.add("stale");
    }
    window.clearTimeout(timer);
    timer = window.setTimeout(() => void runCompare(), DEBOUNCE_MS);
  };

  const commit = (p: Pattern, opts: { rerenderEditor?: boolean } = {}) => {
    st.pattern = p;
    savePattern(p);
    if (opts.rerenderEditor) {
      editor.innerHTML = renderEditor({ pattern: p, cards: st.cards });
      const presets = head.querySelector<HTMLElement>(".presets");
      const desc = head.querySelector<HTMLElement>(".preset-desc");
      const holder = document.createElement("div");
      holder.innerHTML = renderPresets(p);
      presets?.replaceWith(...Array.from(holder.childNodes));
      desc?.remove();
    } else {
      const total = editor.querySelector<HTMLElement>("[data-total]");
      if (total) total.textContent = `월 합계 ≈ ${won(monthlyTotalKrw(p))}`;
    }
    scheduleCompare();
  };

  const runCompare = async () => {
    const seq = ++st.requestSeq;
    const p = st.pattern;
    if (!p.settings.cards.length) {
      st.comparison = null;
      st.error = null;
      st.stale = false;
      renderNow();
      return;
    }
    try {
      const missing = p.settings.cards.filter((id) => !st.details[id]);
      if (missing.length) {
        const fetched = await Promise.all(missing.map((id) => api.card(id)));
        fetched.forEach((d, i) => {
          st.details[missing[i]!] = d;
        });
      }
      const scenario = toScenario(p);
      const enabled = p.items.filter((i) => i.enabled);
      const comparison = enabled.length
        ? await api.compare(patternCardRefs(p), scenario)
        : null;
      if (seq !== st.requestSeq) return; // a newer request superseded this one
      st.comparison = comparison;
      st.error = comparison
        ? null
        : "소비 항목이 하나도 없습니다 — 항목을 추가하거나 예시 패턴을 고르세요.";
      st.stale = false;
    } catch (err) {
      if (seq !== st.requestSeq) return;
      st.error = err instanceof Error ? err.message : String(err);
      st.stale = false;
    }
    renderNow();
  };

  const viewModel = (): ResultsViewModel => {
    const c = st.comparison;
    const cards = c ? summarizeCards(c, st.details, st.pattern.settings) : [];
    const matrix = c
      ? itemMatrix(c, st.pattern.items, st.details, st.pattern.settings)
      : [];
    return {
      pattern: st.pattern,
      cards,
      matrix,
      months: c?.months ?? st.pattern.settings.months,
      winner: c?.winner ?? null,
      advantage: c?.advantage ? (Object.values(c.advantage)[0] ?? null) : null,
      stale: st.stale,
      error: st.error,
      sensitivityItemId: st.sensitivityItemId,
      sensitivity: st.sensitivity,
      sensitivityBusy: st.sensitivityBusy,
    };
  };

  const renderNow = () => {
    results.innerHTML = renderResults(viewModel());
  };

  const runSensitivity = async () => {
    const itemId =
      st.sensitivityItemId ??
      st.pattern.items.find((i) => i.enabled)?.id ??
      null;
    const item = st.pattern.items.find((i) => i.id === itemId);
    if (!item) return;
    st.sensitivityItemId = item.id;
    st.sensitivityBusy = true;
    renderNow();
    const t = templateOf(item);
    // The engine sweeps the demand's amount in the demand's own currency; the
    // range endpoint takes KRW money, so USD items are swept in KRW-equivalent
    // terms only when the item itself is billed in KRW.
    const fx = st.pattern.settings.fxRate;
    const currentKrw = itemMonthlyKrw(item, fx);
    const to = Math.max(
      t.step * 10,
      Math.ceil((currentKrw * 2.5) / 10000) * 10000,
    );
    const resolution = Math.max(1000, Math.round(to / 40 / 1000) * 1000);
    try {
      if (t.currency !== "KRW")
        throw new Error(
          "USD 항목은 구간 분석을 지원하지 않습니다 (엔진의 구간 분석은 원화 금액만 훑습니다). 금액을 직접 바꿔 비교하세요.",
        );
      const r = await api.range1D(
        patternCardRefs(st.pattern),
        toScenario(st.pattern),
        { demand: item.id, from: 0, to },
        resolution,
        "current",
      );
      st.sensitivity = r;
    } catch (err) {
      st.sensitivity = null;
      st.sensitivityBusy = false;
      renderNow();
      const out = results.querySelector<HTMLElement>("[data-sens-out]");
      if (out)
        out.innerHTML = `<pre class="error">${escapeHtml(err instanceof Error ? err.message : String(err))}</pre>`;
      return;
    }
    st.sensitivityBusy = false;
    renderNow();
  };

  // ── editor events (delegated) ─────────────────────────────────────────
  const itemOf = (el: HTMLElement, attr: string) => el.dataset[attr]!;

  editor.addEventListener("input", (e) => {
    const el = e.target as HTMLInputElement;
    if (el.matches("[data-amount-range]")) {
      const id = itemOf(el, "amountRange");
      const amount = Number(el.value);
      const num = editor.querySelector<HTMLInputElement>(
        `[data-amount="${CSS.escape(id)}"]`,
      );
      if (num) num.value = String(amount);
      applyAmount(id, amount);
    } else if (el.matches("[data-amount]")) {
      const id = itemOf(el, "amount");
      const amount = Math.max(0, Number(el.value) || 0);
      const range = editor.querySelector<HTMLInputElement>(
        `[data-amount-range="${CSS.escape(id)}"]`,
      );
      if (range) range.value = String(Math.min(Number(range.max), amount));
      applyAmount(id, amount);
    }
  });

  const applyAmount = (id: string, amount: number) => {
    const p = updateItem(st.pattern, id, { amount });
    const item = p.items.find((i) => i.id === id);
    if (item) refreshItemLabels(item, p);
    commit(p);
  };

  const refreshItemLabels = (item: Pattern["items"][number], p: Pattern) => {
    const t = templateOf(item);
    const summary = editor.querySelector<HTMLElement>(
      `[data-summary="${CSS.escape(item.id)}"]`,
    );
    if (summary) {
      const krw =
        t.currency === "USD"
          ? ` <span class="muted">(≈ ${escapeHtml(won(itemMonthlyKrw(item, p.settings.fxRate)))})</span>`
          : "";
      summary.innerHTML = `${escapeHtml(itemSummary(item))}${krw}`;
    }
    const per = editor.querySelector<HTMLElement>(
      `[data-per="${CSS.escape(item.id)}"]`,
    );
    if (per)
      per.textContent = `(건당 ${amountLabel(t.currency, item.count > 0 ? item.amount / item.count : item.amount)})`;
  };

  editor.addEventListener("change", (e) => {
    const el = e.target as HTMLInputElement | HTMLSelectElement;
    if (el.matches("[data-count]")) {
      const id = itemOf(el, "count");
      const count = Math.min(
        31,
        Math.max(1, Math.floor(Number(el.value) || 1)),
      );
      (el as HTMLInputElement).value = String(count);
      const p = updateItem(st.pattern, id, { count });
      const item = p.items.find((i) => i.id === id);
      if (item) refreshItemLabels(item, p);
      commit(p);
    } else if (el.matches("[data-toggle]")) {
      const id = itemOf(el, "toggle");
      const key = el.dataset.toggleKey as Toggle;
      commit(setToggle(st.pattern, id, key, (el as HTMLInputElement).checked));
    } else if (el.matches("[data-enabled]")) {
      const id = itemOf(el, "enabled");
      const enabled = (el as HTMLInputElement).checked;
      el.closest(".pitem")?.classList.toggle("disabled", !enabled);
      commit(updateItem(st.pattern, id, { enabled }));
    } else if (el.matches("[data-set-months]")) {
      commit(
        updateSettings(st.pattern, {
          months: Math.min(36, Math.max(1, Math.floor(Number(el.value) || 12))),
        }),
      );
    } else if (el.matches("[data-set-start]")) {
      if (/^\d{4}-\d{2}$/.test(el.value))
        commit(updateSettings(st.pattern, { startMonth: el.value }));
    } else if (el.matches("[data-set-fee]")) {
      commit(
        updateSettings(st.pattern, {
          feeMode:
            el.value === "existing_portfolio"
              ? "existing_portfolio"
              : "acquisition",
        }),
      );
    } else if (el.matches("[data-set-fx]")) {
      const p = updateSettings(st.pattern, {
        fxRate: Math.max(1, Number(el.value) || 1350),
      });
      for (const item of p.items) refreshItemLabels(item, p);
      commit(p);
    } else if (el.matches("[data-set-mile]")) {
      commit(
        updateSettings(st.pattern, {
          mileValue: Math.max(0, Number(el.value) || 0),
        }),
      );
    } else if (el.matches("[data-set-card]")) {
      const id = el.dataset.setCard!;
      const on = (el as HTMLInputElement).checked;
      const cards = st.pattern.settings.cards.filter((c) => c !== id);
      if (on) cards.push(id);
      // keep catalog order
      const ordered = st.cards
        .map((c) => c.card_id)
        .filter((c) => cards.includes(c));
      commit(updateSettings(st.pattern, { cards: ordered }));
    }
  });

  editor.addEventListener("click", (e) => {
    const el = (e.target as HTMLElement).closest<HTMLElement>(
      "[data-remove],[data-add]",
    );
    if (!el) return;
    if (el.matches("[data-remove]")) {
      commit(removeItem(st.pattern, el.dataset.remove!), {
        rerenderEditor: true,
      });
    } else if (el.matches("[data-add]")) {
      const kind =
        editor.querySelector<HTMLSelectElement>("[data-add-kind]")?.value;
      if (kind && TEMPLATE_BY_KIND[kind])
        commit(addItem(st.pattern, kind), { rerenderEditor: true });
    }
  });

  head.addEventListener("click", (e) => {
    const el = (e.target as HTMLElement).closest<HTMLElement>("[data-preset]");
    if (!el) return;
    const id = el.dataset.preset!;
    const base = { ...defaultSettings(), cards: st.pattern.settings.cards };
    if (id === "__empty") {
      commit(
        { version: 1, presetId: null, items: [], settings: base },
        { rerenderEditor: true },
      );
      return;
    }
    const preset = PRESETS.find((p) => p.id === id);
    if (preset)
      commit(patternFromPreset(preset, base), { rerenderEditor: true });
  });

  // ── results events ────────────────────────────────────────────────────
  results.addEventListener("change", (e) => {
    const el = e.target as HTMLSelectElement;
    if (el.matches("[data-sens-item]")) st.sensitivityItemId = el.value;
  });
  results.addEventListener("click", (e) => {
    const el = (e.target as HTMLElement).closest<HTMLElement>(
      "[data-sens-run],[data-send-scenario],[data-show-json]",
    );
    if (!el) return;
    if (el.matches("[data-sens-run]")) {
      const sel = results.querySelector<HTMLSelectElement>("[data-sens-item]");
      if (sel) st.sensitivityItemId = sel.value;
      void runSensitivity();
    } else if (el.matches("[data-send-scenario]")) {
      const scenario = toScenario(st.pattern);
      appState.scenario = { ...scenario, id: "usage-pattern", cards_owned: [] };
      appState.cards = [...st.pattern.settings.cards];
      for (const id of st.pattern.settings.cards) {
        const refs = patternCardRefs(st.pattern).find(
          (r) => typeof r !== "string" && r.card_id === id,
        );
        if (refs && typeof refs !== "string")
          appState.assumptions[id] = refs.assumptions;
      }
      saveState(appState);
      location.hash = "#/scenario";
    } else if (el.matches("[data-show-json]")) {
      const pre = results.querySelector<HTMLElement>("[data-scenario-json]");
      if (pre) {
        pre.textContent = JSON.stringify(toScenario(st.pattern), null, 2);
        pre.classList.toggle("hidden");
      }
    }
  });

  await runCompare();
}
