import { describe, expect, it } from "vitest";

import {
  demandAmount,
  monthlyTotal,
  setCurrentBatches,
  setDemandAmount,
  setFxRate,
  setMonths,
} from "./scenario-edit";
import type { Demand, Scenario } from "./types";

const demand = (
  id: string,
  amount: Demand["amount"],
  extra: Partial<Demand> = {},
): Demand => ({
  id,
  display_name: null,
  recurrence: "monthly",
  day_of_month: 1,
  amount,
  merchant: "m",
  category: null,
  channel: "direct_card",
  geography: "domestic",
  attributes: [],
  alternatives: [],
  card: null,
  flexibility: {
    batching: {
      allowed: false,
      current_batches: 1,
      min_batches: 1,
      max_batches: 1,
    },
    date_window: { days: 0 },
    card_assignment: { allowed: false },
  },
  ...extra,
});

const scenario: Scenario = {
  scenario_version: 1,
  id: "t",
  description: null,
  horizon: { start_month: "2025-03", months: 12 },
  warmup_months: 1,
  posting_lag_days: 2,
  prior_metrics: {},
  fx_quotes: [
    {
      base: "USD",
      quote: "KRW",
      rate: 1350,
      source: "user",
      snapshot_id: null,
    },
  ],
  fee_mode: "acquisition",
  card_anniversary: null,
  cards_owned: ["a"],
  cards_considered: ["b"],
  fixed_demands: [
    demand("living", { KRW: 150000 }),
    demand("claude", { USD: 200 }, { geography: "overseas" }),
    demand("opt", { optional_up_to: { KRW: 50000 } }),
  ],
  flexible_demands: [
    demand(
      "goods",
      { KRW: 120000 },
      {
        flexibility: {
          batching: {
            allowed: true,
            current_batches: 4,
            min_batches: 1,
            max_batches: 2,
          },
          date_window: { days: 20 },
          card_assignment: { allowed: true },
        },
      },
    ),
  ],
};

describe("scenario editing", () => {
  it("reads baseline amounts, treating optional demand as zero", () => {
    expect(demandAmount(scenario.fixed_demands[0]!)).toBe(150000);
    expect(demandAmount(scenario.fixed_demands[2]!)).toBe(0);
  });
  it("sums monthly demand with USD converted at the quote", () => {
    expect(monthlyTotal(scenario)).toBe(150000 + 200 * 1350 + 120000);
  });
  it("changes one demand's amount without touching the others", () => {
    const s = setDemandAmount(scenario, "living", 200000);
    expect(demandAmount(s.fixed_demands[0]!)).toBe(200000);
    expect(s.fixed_demands[1]!.amount).toEqual({ USD: 200 });
    expect(scenario.fixed_demands[0]!.amount).toEqual({ KRW: 150000 });
  });
  it("keeps USD demands in USD", () => {
    const s = setDemandAmount(scenario, "claude", 250);
    expect(s.fixed_demands[1]!.amount).toEqual({ USD: 250 });
  });
  it("edits current batching, the FX quote, and the horizon", () => {
    expect(
      setCurrentBatches(scenario, "goods", 2).flexible_demands[0]!.flexibility
        .batching.current_batches,
    ).toBe(2);
    expect(setFxRate(scenario, 1400).fx_quotes[0]!.rate).toBe(1400);
    expect(setMonths(scenario, 0).horizon.months).toBe(1);
  });
});
