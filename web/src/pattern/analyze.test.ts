import { describe, expect, it } from "vitest";

import type {
  CardComparison,
  CardDetail,
  ComparisonResult,
  RuleTrace,
} from "../types";
import {
  demandOfTransaction,
  itemMatrix,
  summarizeCards,
  valuationFor,
} from "./analyze";
import { defaultSettings, newItem, type PatternItem } from "./model";

const settings = { ...defaultSettings(new Date(2026, 7, 18)), mileValue: 15 };

function rule(
  tx: string,
  ruleId: string,
  reward: Record<string, number> | null,
  reason?: string,
): RuleTrace {
  return {
    event: "rule_evaluated",
    transaction_id: tx,
    rule_id: ruleId,
    period: "2026-09",
    matched: true,
    rewarded: !!reward,
    ...(reason ? { reason } : {}),
    ...(reward
      ? {
          reward: {
            final_reward: reward,
            raw_reward: reward,
            base_amount: { KRW: 1 },
            pool_remaining_before: null,
            selection: null,
          },
        }
      : {}),
  };
}

function card(
  id: string,
  name: string,
  net: number,
  gross: number,
  trace: RuleTrace[],
  ruleTotals: Record<string, Record<string, number>>,
  points: Record<string, number> = {},
): CardComparison {
  return {
    card_id: id,
    display_name: name,
    verification_status:
      id === "shinhan-air-one" ? "assumption_based" : "verified",
    gross_rewards: { KRW: gross },
    card_fees: { KRW: 0 },
    foreign_fees: { KRW: 0 },
    net_value: { KRW: net },
    monthly_equivalent: { KRW: net / 2 },
    explanation: [{ kind: "line", text: `${name} explanation` }],
    evaluation: {
      gross_rewards: { KRW: gross },
      points_earned: points,
      points_value: { KRW: 0 },
      card_fees: { KRW: 0 },
      foreign_fees: { KRW: 0 },
      net_card_value: { KRW: net },
      periods: [
        {
          period: "2026-09",
          gross_rewards: { KRW: gross / 2 },
          discounts: { KRW: 0 },
          cashback: { KRW: 0 },
          rule_totals: Object.fromEntries(
            Object.entries(ruleTotals).map(([k, v]) => [
              k,
              Object.fromEntries(Object.entries(v).map(([u, n]) => [u, n / 2])),
            ]),
          ),
          pools: [
            {
              pool_id: "integrated-discount",
              used: { KRW: 3000 },
              capacity: { KRW: 10000 },
            },
          ],
        },
        {
          period: "2026-10",
          gross_rewards: { KRW: gross / 2 },
          discounts: { KRW: 0 },
          cashback: { KRW: 0 },
          rule_totals: Object.fromEntries(
            Object.entries(ruleTotals).map(([k, v]) => [
              k,
              Object.fromEntries(Object.entries(v).map(([u, n]) => [u, n / 2])),
            ]),
          ),
          pools: [
            {
              pool_id: "integrated-discount",
              used: { KRW: 0 },
              capacity: { KRW: 0 },
            },
          ],
        },
      ],
      trace,
      meta: {
        verification_status: "verified",
        card_program_version: "v",
        assumptions: [],
        scenario_hash: "h",
      },
    },
  };
}

const items: PatternItem[] = [
  newItem("online-shopping", [], { amount: 120000, count: 2 }),
  newItem("dining", [], { amount: 50000, count: 1 }),
];
items.push(newItem("dining", items, { amount: 30000, count: 1 })); // "dining-2"

const happy = card(
  "shinhan-happy",
  "신한카드 국민행복",
  6000,
  6000,
  [
    rule("online-shopping-2026-09-1", "online-shopping", { KRW: 1500 }),
    rule(
      "online-shopping-2026-09-2",
      "online-shopping",
      null,
      "eligible_transaction_count_exhausted",
    ),
    rule("online-shopping-2026-10-1", "online-shopping", { KRW: 1500 }),
    rule(
      "online-shopping-2026-10-2",
      "online-shopping",
      null,
      "pool_exhausted",
    ),
    rule("dining-2026-09-1", "hospital-pharmacy", null, "not_matched"),
    rule("dining-2-2026-09-1", "online-shopping", { KRW: 3000 }),
  ],
  { "online-shopping": { KRW: 6000 } },
);
const air = card(
  "shinhan-air-one",
  "신한카드 Air One",
  9000,
  9000,
  [
    rule("online-shopping-2026-09-1", "base-miles", {
      "POINTS:kal-miles": 100,
    }),
    rule("online-shopping-2026-10-1", "base-miles", {
      "POINTS:kal-miles": 100,
    }),
    rule("dining-2026-09-1", "base-miles", { "POINTS:kal-miles": 200 }),
    rule("dining-2026-09-1", "plus-overseas-points", { "POINTS:mysh": 3000 }),
  ],
  {
    "base-miles": { "POINTS:kal-miles": 400 },
    "plus-overseas-points": { "POINTS:mysh": 3000 },
  },
  { "kal-miles": 400, mysh: 3000 },
);

const comparison: ComparisonResult = {
  cards: [happy, air],
  winner: "shinhan-air-one",
  advantage: { KRW: 3000 },
  months: 2,
  fee_mode: "acquisition",
  explanation: [],
};

const airDetail = {
  card_id: "shinhan-air-one",
  surface: {
    card: {
      id: "shinhan-air-one",
      display_name: "신한카드 Air One",
      issuer: null,
      points: [
        {
          id: "kal-miles",
          value_per_point: { unresolved: { reason: "", candidates: [] } },
        },
        { id: "mysh", value_per_point: { KRW: 1 } },
      ],
    },
    sources: [],
    benefits: [
      {
        id: "base-miles",
        display_name: "기본적립 — 1천원당 1마일리지",
      } as never,
      { id: "plus-overseas-points", display_name: "플러스 혜택" } as never,
    ],
    fees: [],
    benefit_pools: [],
    unmodeled_clauses: [],
  },
  program: null,
  compile_errors: [],
  verification_status: "assumption_based",
  needs_assumptions: true,
  unresolved: [],
  source_status: "current",
  provenance_issues: [],
} as unknown as CardDetail;

const happyDetail = {
  ...airDetail,
  card_id: "shinhan-happy",
  surface: {
    ...airDetail.surface,
    card: {
      id: "shinhan-happy",
      display_name: "신한카드 국민행복",
      issuer: null,
    },
    benefits: [
      { id: "online-shopping", display_name: "온라인몰 5% 할인" } as never,
    ],
    benefit_pools: [
      {
        id: "integrated-discount",
        display_name: "통합할인한도",
        capacity: null,
        provenance: [],
      },
    ],
  },
} as unknown as CardDetail;

const details = { "shinhan-air-one": airDetail, "shinhan-happy": happyDetail };

describe("valuation", () => {
  it("uses declared point values and fills unresolved ones from assumptions", () => {
    const v = valuationFor(airDetail, [
      { path: "card.points.kal-miles.value_per_point", value: { KRW: 15 } },
    ]);
    expect(v).toEqual({ KRW: 1, "POINTS:mysh": 1, "POINTS:kal-miles": 15 });
    expect(valuationFor(undefined, [])).toEqual({ KRW: 1 });
  });
});

describe("summarizeCards", () => {
  const cards = summarizeCards(comparison, details, settings);
  it("ranks by net value and reports the gap to the winner", () => {
    expect(cards.map((c) => [c.cardId, c.rank, c.gapToWinner])).toEqual([
      ["shinhan-air-one", 1, 0],
      ["shinhan-happy", 2, 3000],
    ]);
    expect(cards[0]!.short).toBe("Air One");
    expect(cards[0]!.status).toBe("assumption_based");
  });
  it("labels rule totals from the card detail and values points", () => {
    const air1 = cards[0]!;
    expect(air1.ruleTotals.map((t) => [t.label, t.krw])).toEqual([
      ["기본적립 — 1천원당 1마일리지", 6000],
      ["플러스 혜택", 3000],
    ]);
    expect(air1.valuationConsistent).toBe(true); // 6,000 + 3,000 = gross 9,000
    expect(air1.points).toEqual([
      { unit: "kal-miles", amount: 400 },
      { unit: "mysh", amount: 3000 },
    ]);
  });
  it("sums waived foreign fees from transaction_fee_waived events", () => {
    const sol = card(
      "shinhan-sol-travel",
      "신한카드 SOL트래블",
      1000,
      1000,
      [],
      {
        "overseas-points": { KRW: 1000 },
      },
    );
    sol.evaluation.trace = [
      {
        event: "transaction_fee_waived",
        transaction_id: "overseas-2026-09-1",
        fee_id: "foreign-brand-fee",
        kind: "foreign_brand_fee",
        amount: { KRW: 10000 },
        metric_id: "previous-month-domestic-spend",
        metric_value: { KRW: 500000 },
        threshold: { KRW: 400000 },
      },
      {
        event: "transaction_fee_waived",
        transaction_id: "overseas-2026-09-1",
        fee_id: "issuer-foreign-service-fee",
        kind: "issuer_foreign_service_fee",
        amount: { KRW: 1800 },
        metric_id: "previous-month-domestic-spend",
        metric_value: { KRW: 500000 },
        threshold: { KRW: 400000 },
      },
    ];
    const [summary] = summarizeCards(
      { ...comparison, cards: [sol] },
      details,
      settings,
    );
    expect(summary!.feesWaived).toBe(11800);
    expect(cards[0]!.feesWaived).toBe(0);
  });
  it("counts exclusive-with exclusions as a blocker reason", () => {
    const kb = card(
      "kb-you-wish-up",
      "KB YOU Wish up 카드",
      500,
      500,
      [
        rule("telecom-2026-09-1", "telecom", { KRW: 2500 }),
        rule(
          "telecom-2026-09-1",
          "kb-pay",
          null,
          "already_rewarded_by_other_rule",
        ),
      ],
      { telecom: { KRW: 2500 } },
    );
    const [summary] = summarizeCards(
      { ...comparison, cards: [kb] },
      details,
      settings,
    );
    expect(summary!.blockers).toEqual({ already_rewarded_by_other_rule: 1 });
  });
  it("summarises pool usage including months at zero capacity", () => {
    const h = cards[1]!;
    expect(h.pools).toEqual([
      {
        poolId: "integrated-discount",
        label: "통합할인한도",
        unit: "KRW",
        avgUsed: 1500,
        avgCapacity: 5000,
        monthsAtZero: 1,
        monthsFull: 0,
      },
    ]);
  });
});

describe("itemMatrix", () => {
  it("parses demand ids out of transaction ids, even with hyphens", () => {
    expect(demandOfTransaction("online-shopping-2026-09-1")).toBe(
      "online-shopping",
    );
    expect(demandOfTransaction("dining-2-2026-09-1")).toBe("dining-2");
    expect(demandOfTransaction("dining-2026-09-1")).toBe("dining");
  });
  it("aggregates per item × card rewards per month with reasons", () => {
    const rows = itemMatrix(comparison, items, details, settings);
    expect(rows.map((r) => r.itemId)).toEqual([
      "online-shopping",
      "dining",
      "dining-2",
    ]);
    const online = rows[0]!;
    expect(online.cells["shinhan-happy"]).toMatchObject({
      krwPerMonth: 1500, // 3,000 over 2 months
      rewardedTx: 2,
      totalTx: 4,
      reasons: { eligible_transaction_count_exhausted: 1, pool_exhausted: 1 },
      rules: ["online-shopping"],
    });
    expect(online.cells["shinhan-air-one"]).toMatchObject({
      krwPerMonth: 1500, // 200 miles × ₩15 / 2 months
      native: { "POINTS:kal-miles": 100 },
      reasons: {},
    });
    expect(online.bestCardId).toBeNull(); // exact tie → no highlight
    const dining = rows[1]!;
    expect(dining.cells["shinhan-happy"]!.krwPerMonth).toBe(0);
    expect(dining.cells["shinhan-happy"]!.reasons).toEqual({}); // not_matched is not a "reason" chip
    expect(dining.cells["shinhan-air-one"]!.krwPerMonth).toBe(
      (200 * 15 + 3000) / 2,
    );
    expect(dining.bestCardId).toBe("shinhan-air-one");
    const dining2 = rows[2]!;
    expect(dining2.cells["shinhan-happy"]!.krwPerMonth).toBe(1500);
    expect(dining2.bestCardId).toBe("shinhan-happy");
  });
});
