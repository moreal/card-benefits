import { describe, expect, it } from "vitest";

import {
  benefitSummary,
  guessValue,
  poolCapacity,
} from "~/pages/CardDetailPage";
import type { SurfaceBenefit } from "~/types";

const benefit = (over: Partial<SurfaceBenefit>): SurfaceBenefit => ({
  id: "b",
  display_name: null,
  when: {},
  reward: { percentage_off: 0.05 },
  limits: null,
  consumes_pool: null,
  provenance: [],
  ...over,
});

describe("card detail summaries", () => {
  it("describes discounts with caps, counts and pools", () => {
    expect(
      benefitSummary(
        benefit({
          limits: {
            per_transaction_reward: { KRW: 5000 },
            per_period_reward: null,
            eligible_transactions: {
              period: "calendar_month",
              max_count: 2,
              selection: "chronological",
            },
          },
          consumes_pool: "integrated-discount",
        }),
      ),
    ).toBe(
      "5% 할인 · 건당 최대 ₩5,000 · 월 2회 (chronological) · 풀: integrated-discount",
    );
  });

  it("describes metric-tiered rates and spend caps (decision 0024)", () => {
    expect(
      benefitSummary(
        benefit({
          reward: {
            points_rate_by_metric: {
              points: "mysh",
              metric: "previous-month-spend",
              tiers: [
                { min_inclusive: { KRW: 0 }, rate: 0.01 },
                { min_inclusive: { KRW: 500000 }, rate: 0.05 },
              ],
            },
          },
          limits: {
            per_transaction_reward: null,
            per_period_reward: null,
            per_period_transaction_amount: {
              period: "calendar_month",
              max: { KRW: 100000 },
            },
            eligible_transactions: null,
          },
        }),
      ),
    ).toBe("전월 실적 구간별 1~5% 적립 (mysh) · 월 결제금액 ₩100,000까지");
  });

  it("describes metric-tiered discounts and unresolved rewards", () => {
    expect(
      benefitSummary(
        benefit({
          reward: {
            percentage_off_by_metric: {
              metric: "prev",
              tiers: [{ min_inclusive: { KRW: 300000 }, rate: 0.1 }],
            },
          },
        }),
      ),
    ).toBe("전월 실적 구간별 10~10% 할인");
    expect(
      benefitSummary(
        benefit({ reward: { unresolved: { reason: "기준유가 필요" } } }),
      ),
    ).toBe("약관만으로 확정 불가 (가정 필요 — 기준유가 필요)");
  });

  it("describes point rewards and several count limits", () => {
    expect(
      benefitSummary(
        benefit({
          reward: { fixed_points: { points: "mysh", amount: 1000 } },
          limits: {
            per_transaction_reward: null,
            per_period_reward: null,
            eligible_transactions: [
              {
                period: "calendar_day",
                max_count: 1,
                selection: { unresolved: {} },
              },
              {
                period: "calendar_month",
                max_count: { tiered: {} },
                selection: "chronological",
              },
            ],
          },
        }),
      ),
    ).toBe(
      "1,000P 적립 (mysh) · 일 1회 (선택 기준 미정) · 월 실적별 횟수 (chronological)",
    );
    expect(
      benefitSummary(
        benefit({
          reward: {
            points_per_unit: {
              points: "kal-miles",
              unit: { KRW: 1000 },
              points_per_unit: 1,
            },
          },
          limits: {
            per_transaction_reward: null,
            per_period_reward: {
              period: "calendar_month",
              max: { "POINTS:kal-miles": 2000 },
            },
            eligible_transactions: null,
          },
        }),
      ),
    ).toBe("₩1,000당 1P (kal-miles) · 월 최대 2,000 마일");
    expect(
      benefitSummary(
        benefit({
          reward: {
            points_rate_by_amount: {
              points: "mysh",
              tiers: [{ rate: 0.005 }, { rate: 0.03 }],
            },
          },
        }),
      ),
    ).toBe("건당 금액별 0.5~3% 적립 (mysh)");
  });

  it("renders tiered pool capacities readably", () => {
    expect(
      poolCapacity({
        tiered: {
          metric: "previous-month-spend",
          tiers: [
            {
              min_inclusive: { KRW: 300000 },
              max_exclusive: { KRW: 600000 },
              value: { KRW: 10000 },
            },
            { min_inclusive: { KRW: 600000 }, value: { KRW: 20000 } },
          ],
        },
      }),
    ).toBe(
      "previous-month-spend 기준 — ₩300,000~₩600,000: ₩10,000 · ₩600,000~: ₩20,000",
    );
    expect(poolCapacity({ KRW: 5000 })).toBe("₩5,000");
  });

  it("guesses editable values from candidates", () => {
    expect(guessValue({ candidates: ["{KRW: 15}", "{KRW: 20}"] })).toEqual({
      KRW: 15,
    });
    expect(guessValue({ candidates: ["chronological"] })).toBe("chronological");
    expect(guessValue({ candidates: [] })).toBeNull();
  });
});
