import type { Demand, Money, Scenario } from "./types";
import { moneyAmount } from "./format";

/** Pure scenario transformations used by the editor (unit-tested). */

export function allDemands(s: Scenario): Demand[] {
  return [...s.fixed_demands, ...s.flexible_demands];
}

export function demandAmount(d: Demand): number {
  const a = d.amount as Record<string, unknown>;
  if ("required_range" in a)
    return moneyAmount((a.required_range as { min: Money }).min);
  if ("optional_up_to" in a) return 0;
  return moneyAmount(d.amount as Money);
}

export function isOptional(d: Demand): boolean {
  return "optional_up_to" in (d.amount as Record<string, unknown>);
}

/** Replace a demand's amount with a required_exact KRW amount (does not touch USD demands). */
export function setDemandAmount(
  s: Scenario,
  id: string,
  amount: number,
): Scenario {
  const patch = (d: Demand): Demand => {
    if (d.id !== id) return d;
    const currency = Object.keys(d.amount as Money)[0] ?? "KRW";
    if (currency !== "KRW" && !("required_range" in (d.amount as object)))
      return { ...d, amount: { [currency]: amount } };
    return { ...d, amount: { KRW: amount } };
  };
  return {
    ...s,
    fixed_demands: s.fixed_demands.map(patch),
    flexible_demands: s.flexible_demands.map(patch),
  };
}

export function setCurrentBatches(
  s: Scenario,
  id: string,
  n: number,
): Scenario {
  const patch = (d: Demand): Demand =>
    d.id === id
      ? {
          ...d,
          flexibility: {
            ...d.flexibility,
            batching: { ...d.flexibility.batching, current_batches: n },
          },
        }
      : d;
  return {
    ...s,
    fixed_demands: s.fixed_demands.map(patch),
    flexible_demands: s.flexible_demands.map(patch),
  };
}

export function setFxRate(s: Scenario, rate: number): Scenario {
  const quotes = s.fx_quotes.length
    ? s.fx_quotes.map((q, i) => (i === 0 ? { ...q, rate } : q))
    : [{ base: "USD", quote: "KRW", rate, source: "user", snapshot_id: null }];
  return { ...s, fx_quotes: quotes };
}

export function setFeeMode(s: Scenario, mode: string): Scenario {
  return { ...s, fee_mode: mode };
}

export function setMonths(s: Scenario, months: number): Scenario {
  return {
    ...s,
    horizon: { ...s.horizon, months: Math.max(1, Math.floor(months)) },
  };
}

export function setCards(
  s: Scenario,
  owned: string[],
  considered: string[],
): Scenario {
  return { ...s, cards_owned: owned, cards_considered: considered };
}

/** Sum of monthly KRW demand (USD converted with the first quote) — informational only. */
export function monthlyTotal(s: Scenario): number {
  const rate = s.fx_quotes[0]?.rate ?? 0;
  return allDemands(s).reduce((sum, d) => {
    if (isOptional(d)) return sum;
    const alt = d.alternatives.find((a) => a.default) ?? d.alternatives[0];
    const amount = alt ? alt.amount : (d.amount as Money);
    const [currency, value] = Object.entries(amount)[0] ?? ["KRW", 0];
    if (currency === "KRW") return sum + value;
    if (currency === "USD") return sum + value * rate;
    return sum;
  }, 0);
}
