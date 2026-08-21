import { describe, expect, it } from "vitest";

import { PRESETS, TEMPLATES } from "./catalog";
import {
  addItem,
  decodePatternParam,
  defaultPattern,
  defaultSettings,
  encodePatternParam,
  itemLabel,
  itemToDemand,
  monthlyTotalKrw,
  newItem,
  nextMonthKey,
  normalizePattern,
  type Pattern,
  patternCardRefs,
  patternFromPreset,
  removeItem,
  setToggle,
  toScenario,
  updateItem,
} from "./model";

const NOW = new Date(2026, 7, 18); // 2026-08-18

const money = (m: unknown) => Object.entries(m as Record<string, number>)[0]!;

describe("share links", () => {
  it("round-trips a pattern through the URL parameter", () => {
    const p = defaultPattern(NOW);
    const encoded = encodePatternParam(p);
    expect(encoded).toMatch(/^[A-Za-z0-9_-]+$/); // URL-safe, no padding
    expect(decodePatternParam(encoded)).toEqual(p);
  });
  it("rejects malformed parameters instead of throwing", () => {
    expect(decodePatternParam("not-base64!!!")).toBeNull();
    expect(decodePatternParam(btoa("[1,2,3"))).toBeNull();
    expect(decodePatternParam("")).toBeNull();
  });
  it("normalizes decoded patterns (unknown kinds dropped, settings clamped)", () => {
    const p = defaultPattern(NOW);
    const tampered = {
      ...p,
      items: [
        ...p.items,
        {
          id: "x",
          kind: "no-such-kind",
          amount: 1,
          count: 1,
          toggles: {},
          enabled: true,
        },
      ],
      settings: { ...p.settings, months: 999 },
    };
    const decoded = decodePatternParam(encodePatternParam(tampered));
    expect(decoded?.items.map((i) => i.kind)).toEqual(
      p.items.map((i) => i.kind),
    );
    expect(decoded?.settings.months).toBe(36);
  });
});

describe("pattern → scenario", () => {
  const p = defaultPattern(NOW);

  it("starts from the AI-household example next month with every catalog card", () => {
    expect(p.presetId).toBe("ai-household");
    expect(nextMonthKey(NOW)).toBe("2026-09");
    expect(p.settings.startMonth).toBe("2026-09");
    expect(p.settings.cards).toEqual([
      "shinhan-happy",
      "shinhan-simple-plan",
      "shinhan-mrlife",
      "shinhan-point-plan",
      "shinhan-air-one",
      "shinhan-sol-travel",
      "hyundai-zero-edition3-discount",
      "hyundai-zero-edition3-point",
      "kb-you-wish-up",
      "shinhan-cheoeum",
      "hyundai-zwork-edition2",
      "kb-my-wesh",
      "shinhan-hipoint",
      "hyundai-zfamily-edition2",
      "kb-goodday",
      "kb-kpass",
      "hyundai-zero-up-discount",
    ]);
  });

  it("mirrors the motivating fixture's monthly demand per item", () => {
    const s = toScenario(p);
    const byId = Object.fromEntries(s.fixed_demands.map((d) => [d.id, d]));
    expect(Object.keys(byId).sort()).toEqual(
      [
        "living",
        "overseas",
        "ai-subscription",
        "hospital",
        "ott",
        "membership",
        "online-shopping",
      ].sort(),
    );
    expect(money(byId.living!.amount)).toEqual(["KRW", 150000]);
    expect(money(byId.overseas!.amount)).toEqual(["USD", 200]);
    expect(byId.overseas!.geography).toBe("overseas");
    expect(money(byId["ai-subscription"]!.amount)).toEqual(["KRW", 300000]);
    expect(byId["ai-subscription"]!.alternatives).toEqual([]); // KRW by default, like the fixture
    expect(money(byId.hospital!.amount)).toEqual(["KRW", 40000]); // 2 × 20,000
    expect(byId.hospital!.flexibility.batching.current_batches).toBe(2);
    expect(byId.hospital!.category).toBe("hospital");
    expect(money(byId.ott!.amount)).toEqual(["KRW", 7000]);
    expect(byId.ott!.attributes).toContain("recurring");
    expect(byId.membership!.merchant).toBe("coupang-wow");
    expect(money(byId["online-shopping"]!.amount)).toEqual(["KRW", 120000]);
    expect(byId["online-shopping"]!.flexibility.batching.current_batches).toBe(
      4,
    );
    expect(byId["online-shopping"]!.flexibility.date_window.days).toBe(27);
    expect(byId["online-shopping"]!.day_of_month).toBe(8); // fixture day
    // the fixture's monthly total: 150,000 + 270,000 + 300,000 + 40,000 + 7,000 + 7,890 + 120,000
    expect(monthlyTotalKrw(p)).toBe(894890);
    expect(s.horizon).toEqual({ start_month: "2026-09", months: 12 });
    expect(s.fee_mode).toBe("acquisition");
    expect(s.fx_quotes[0]?.rate).toBe(1350);
    expect(s.flexible_demands).toEqual([]);
    expect(s.cards_considered).toEqual(p.settings.cards);
  });

  it("stamps a single purchase on the template day without a spread window", () => {
    const d = toScenario(p).fixed_demands.find((x) => x.id === "ott")!;
    expect(d.flexibility.batching.current_batches).toBe(1);
    expect(d.flexibility.date_window.days).toBe(0);
    expect(d.time_of_day).toBe("12:00");
    expect(d.weekday).toBeNull();
  });

  it("maps behaviour toggles onto ledger facts", () => {
    const settings = defaultSettings(NOW);
    let q: Pattern = { version: 1, presetId: null, items: [], settings };
    for (const kind of [
      "online-shopping",
      "dining",
      "delivery",
      "telecom",
      "ai-subscription",
      "transit",
    ])
      q = addItem(q, kind);
    q = setToggle(q, "online-shopping", "night", true);
    q = setToggle(q, "online-shopping", "immediate", true);
    q = setToggle(q, "dining", "weekend", true);
    q = setToggle(q, "delivery", "solpay", true);
    q = setToggle(q, "telecom", "autopay", true);
    q = setToggle(q, "ai-subscription", "usd", true);
    q = updateItem(q, "ai-subscription", { amount: 300000 });
    const s = toScenario(q);
    const byId = Object.fromEntries(s.fixed_demands.map((d) => [d.id, d]));
    expect(byId["online-shopping"]!.time_of_day).toBe("22:00");
    expect(byId.dining!.weekday).toBe("saturday");
    expect(byId.dining!.time_of_day).toBe("12:30"); // template default, night off
    expect(byId.delivery!.channel).toBe("sol_pay");
    expect(byId.delivery!.attributes).toContain("in_app_payment");
    expect(byId.telecom!.attributes).toEqual(
      expect.arrayContaining(["autopay", "recurring"]),
    );
    // 즉시결제 toggle (처음 소비관리 보너스) attaches the immediate_paid fact
    expect(byId["online-shopping"]!.attributes).toContain("immediate_paid");
    // 대중교통 item carries the public_transport category (Z work 출퇴근 10%)
    expect(byId.transit!.category).toBe("public_transport");
    expect(byId.transit!.channel).toBe("direct_card");
    const ai = byId["ai-subscription"]!;
    expect(ai.alternatives.map((a) => [a.id, a.geography, a.default])).toEqual([
      ["ai-subscription-krw", "domestic", false],
      ["ai-subscription-usd", "overseas", true],
    ]);
    expect(ai.alternatives[1]!.amount).toEqual({ USD: 222.22 }); // 300,000 / 1,350
  });

  it("maps the KB Pay toggle onto the kb_pay channel", () => {
    const settings = defaultSettings(NOW);
    let q: Pattern = { version: 1, presetId: null, items: [], settings };
    q = addItem(q, "dining");
    q = setToggle(q, "dining", "kbpay", true);
    const s = toScenario(q);
    expect(s.fixed_demands[0]!.channel).toBe("kb_pay");
  });

  it("treats SOL페이 and KB Pay as mutually exclusive channels", () => {
    const settings = defaultSettings(NOW);
    let q: Pattern = { version: 1, presetId: null, items: [], settings };
    q = addItem(q, "delivery");
    q = setToggle(q, "delivery", "solpay", true);
    q = setToggle(q, "delivery", "kbpay", true);
    expect(q.items[0]!.toggles).toMatchObject({ kbpay: true, solpay: false });
    q = setToggle(q, "delivery", "solpay", true);
    expect(q.items[0]!.toggles).toMatchObject({ kbpay: false, solpay: true });
    // note: the delivery template offers solpay only; channel projection is
    // covered by the dining test above
  });

  it("ignores toggles a template does not offer", () => {
    const settings = defaultSettings(NOW);
    let q: Pattern = { version: 1, presetId: null, items: [], settings };
    q = addItem(q, "living");
    q = setToggle(q, "living", "night", true);
    const d = itemToDemand(q.items[0]!, q.items, settings);
    expect(d.time_of_day).toBe("12:00");
  });

  it("splits a monthly total into the declared number of purchases", () => {
    const settings = defaultSettings(NOW);
    const item = newItem("convenience", [], { amount: 60000, count: 12 });
    const d = itemToDemand(item, [item], settings);
    expect(d.flexibility.batching).toEqual({
      allowed: false,
      current_batches: 12,
      min_batches: 12,
      max_batches: 12,
    });
    expect(d.flexibility.date_window.days).toBe(27);
    expect(d.category).toBe("convenience_store");
  });

  it("keeps ids unique and numbers duplicate labels", () => {
    let q: Pattern = {
      version: 1,
      presetId: null,
      items: [],
      settings: defaultSettings(NOW),
    };
    q = addItem(q, "dining");
    q = addItem(q, "dining");
    expect(q.items.map((i) => i.id)).toEqual(["dining", "dining-2"]);
    expect(itemLabel(q.items[1]!, q.items)).toBe("외식 (음식점) #2");
    q = removeItem(q, "dining");
    expect(q.items.map((i) => i.id)).toEqual(["dining-2"]);
    expect(q.presetId).toBeNull();
  });

  it("only sends enabled items", () => {
    const q = updateItem(p, "living", { enabled: false });
    expect(toScenario(q).fixed_demands.map((d) => d.id)).not.toContain(
      "living",
    );
  });

  it("carries the catalog's assumptions in card refs", () => {
    const refs = patternCardRefs({
      ...p,
      settings: { ...p.settings, mileValue: 20 },
    });
    expect(refs[0]).toBe("shinhan-happy");
    const air = refs.find(
      (r) => typeof r !== "string" && r.card_id === "shinhan-air-one",
    );
    expect(air).toBeTruthy();
    if (typeof air !== "string" && air)
      expect(air.assumptions[0]).toMatchObject({
        path: "card.points.kal-miles.value_per_point",
        value: { KRW: 20 },
      });
    const point = refs.find(
      (r) => typeof r !== "string" && r.card_id === "shinhan-point-plan",
    );
    if (typeof point !== "string" && point)
      expect(point.assumptions).toHaveLength(2);
  });

  it("every preset only uses catalog kinds and offered toggles", () => {
    const kinds = new Set(TEMPLATES.map((t) => t.kind));
    for (const preset of PRESETS) {
      for (const it of preset.items) {
        expect(kinds.has(it.kind)).toBe(true);
        const t = TEMPLATES.find((x) => x.kind === it.kind)!;
        for (const tg of it.toggles ?? []) expect(t.toggles).toContain(tg);
      }
      const built = patternFromPreset(preset, defaultSettings(NOW));
      expect(built.items.length).toBe(preset.items.length);
      expect(() => toScenario(built)).not.toThrow();
    }
  });

  it("normalises stored patterns defensively", () => {
    const n = normalizePattern(
      {
        items: [
          { id: "living", kind: "living", amount: "abc", count: 0 },
          { id: "x", kind: "not-a-kind", amount: 1, count: 1 },
        ],
        settings: {
          months: 99,
          startMonth: "nope",
          fxRate: -1,
          cards: ["shinhan-happy", "bogus"],
        },
      },
      NOW,
    );
    expect(n.items).toHaveLength(1);
    expect(n.items[0]).toMatchObject({
      id: "living",
      amount: 0,
      count: 1,
      enabled: true,
    });
    expect(n.settings.months).toBe(36);
    expect(n.settings.startMonth).toBe("2026-09");
    expect(n.settings.fxRate).toBe(1350);
    expect(n.settings.cards).toEqual(["shinhan-happy"]);
    expect(normalizePattern(null, NOW)).toEqual(defaultPattern(NOW));
  });
});
