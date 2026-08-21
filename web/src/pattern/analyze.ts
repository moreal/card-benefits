/**
 * Projections of engine results for the usage-pattern page. These functions
 * only aggregate what the engine already computed (comparison totals, period
 * summaries, per-transaction rule traces); the one place they multiply is the
 * valuation of point rewards, and that uses the same per-point values the
 * engine was given (declared in the card or supplied as an assumption) and is
 * cross-checked against the engine's own gross figure.
 */
import { moneyAmount } from "../format";
import type {
  Assumption,
  CardComparison,
  CardDetail,
  ComparisonResult,
  FeeWaivedEvent,
  Money,
  RuleTrace,
} from "../types";
import { CARD_META, cardColor, cardShort } from "./catalog";
import type { PatternItem, PatternSettings } from "./model";

/** KRW value of one unit of each reward currency ("KRW", "POINTS:mysh", …). */
export type Valuation = Record<string, number>;

/** Per-point values from the card's declared programmes, with unresolved
 * values filled from the assumptions that were sent for the card. */
export function valuationFor(
  detail: CardDetail | undefined,
  assumptions: Assumption[],
): Valuation {
  const v: Valuation = { KRW: 1 };
  const points = (
    detail?.surface.card as
      { points?: { id: string; value_per_point: unknown }[] } | undefined
  )?.points;
  for (const p of points ?? []) {
    const declared = p.value_per_point as Record<string, unknown> | null;
    let value: number | null = null;
    if (declared && typeof declared.KRW === "number") value = declared.KRW;
    else {
      const a = assumptions.find(
        (x) => x.path === `card.points.${p.id}.value_per_point`,
      );
      const av = a?.value as Record<string, unknown> | undefined;
      if (av && typeof av.KRW === "number") value = av.KRW;
    }
    if (value !== null) v[`POINTS:${p.id}`] = value;
  }
  return v;
}

export function valueOf(m: Money | null | undefined, v: Valuation): number {
  if (!m) return 0;
  const [unit, amount] = Object.entries(m)[0] ?? ["KRW", 0];
  const rate = v[unit];
  return rate === undefined ? Number.NaN : amount * rate;
}

export interface RuleTotal {
  ruleId: string;
  label: string;
  native: Money;
  /** KRW value; NaN when the unit has no valuation. */
  krw: number;
}

export interface PoolUsage {
  poolId: string;
  label: string;
  unit: string;
  avgUsed: number;
  avgCapacity: number;
  /** Months in which the pool's capacity was zero (spend tier not reached). */
  monthsAtZero: number;
  monthsFull: number;
}

export interface CardResult {
  cardId: string;
  name: string;
  short: string;
  color: string;
  status: string;
  assumptionNote: string | undefined;
  /** 신규발급 중단 — comparable for holders, not appliable. */
  discontinued: boolean;
  net: number;
  monthly: number;
  gross: number;
  cardFees: number;
  foreignFees: number;
  /** 해외 수수료 중 카드 조건 충족으로 면제된 금액 (transaction_fee_waived). */
  feesWaived: number;
  points: { unit: string; amount: number }[];
  pointsValue: number;
  ruleTotals: RuleTotal[];
  pools: PoolUsage[];
  explanation: string[];
  rank: number;
  /** Winner's net minus this card's net (0 for the winner). */
  gapToWinner: number;
  /** True when the UI's valuation of rule totals reproduces the engine's gross. */
  valuationConsistent: boolean;
  /** Matched-but-unrewarded rule evaluations by reason (why benefits were lost). */
  blockers: Record<string, number>;
}

function labelsFrom(detail: CardDetail | undefined): {
  rules: Record<string, string>;
  pools: Record<string, string>;
} {
  const rules: Record<string, string> = {};
  const pools: Record<string, string> = {};
  for (const b of detail?.surface.benefits ?? [])
    rules[b.id] = b.display_name ?? b.id;
  for (const p of detail?.surface.benefit_pools ?? [])
    pools[p.id] = p.display_name ?? p.id;
  return { rules, pools };
}

export function summarizeCards(
  r: ComparisonResult,
  details: Record<string, CardDetail>,
  settings: PatternSettings,
): CardResult[] {
  const sorted = [...r.cards].sort(
    (a, b) => moneyAmount(b.net_value) - moneyAmount(a.net_value),
  );
  const top = sorted[0] ? moneyAmount(sorted[0].net_value) : 0;
  return sorted.map((c, i) =>
    summarizeCard(c, details[c.card_id], settings, i, top),
  );
}

function summarizeCard(
  c: CardComparison,
  detail: CardDetail | undefined,
  settings: PatternSettings,
  index: number,
  topNet: number,
): CardResult {
  const meta = CARD_META[c.card_id];
  const assumptions = meta?.assumptions(settings) ?? [];
  const valuation = valuationFor(detail, assumptions);
  const labels = labelsFrom(detail);
  const months = Math.max(1, c.evaluation.periods.length);

  const ruleNative: Record<string, Money> = {};
  for (const p of c.evaluation.periods) {
    for (const [ruleId, m] of Object.entries(p.rule_totals)) {
      const [unit, amount] = Object.entries(m)[0] ?? ["KRW", 0];
      const prev = ruleNative[ruleId];
      ruleNative[ruleId] = { [unit]: (prev ? moneyAmount(prev) : 0) + amount };
    }
  }
  const ruleTotals: RuleTotal[] = Object.entries(ruleNative)
    .map(([ruleId, native]) => ({
      ruleId,
      label: labels.rules[ruleId] ?? ruleId,
      native,
      krw: valueOf(native, valuation),
    }))
    .sort((a, b) => (b.krw || 0) - (a.krw || 0));

  const poolAcc: Record<
    string,
    { unit: string; used: number; cap: number; zero: number; full: number }
  > = {};
  for (const p of c.evaluation.periods) {
    for (const u of p.pools) {
      const [unit, cap] = Object.entries(u.capacity)[0] ?? ["KRW", 0];
      const used = moneyAmount(u.used);
      const acc = (poolAcc[u.pool_id] ??= {
        unit,
        used: 0,
        cap: 0,
        zero: 0,
        full: 0,
      });
      acc.used += used;
      acc.cap += cap;
      if (cap === 0) acc.zero++;
      else if (used >= cap) acc.full++;
    }
  }
  const pools: PoolUsage[] = Object.entries(poolAcc).map(([poolId, a]) => ({
    poolId,
    label: labels.pools[poolId] ?? poolId,
    unit: a.unit,
    avgUsed: a.used / months,
    avgCapacity: a.cap / months,
    monthsAtZero: a.zero,
    monthsFull: a.full,
  }));

  const gross = moneyAmount(c.gross_rewards);
  const valuedSum = ruleTotals.reduce(
    (s, t) => s + (Number.isNaN(t.krw) ? 0 : t.krw),
    0,
  );
  const valuationConsistent =
    ruleTotals.every((t) => !Number.isNaN(t.krw)) &&
    Math.abs(valuedSum - gross) <= Math.max(1, ruleTotals.length);

  const net = moneyAmount(c.net_value);
  const blockers = countBlockers(c);
  let feesWaived = 0;
  for (const e of c.evaluation.trace) {
    if (e.event !== "transaction_fee_waived") continue;
    feesWaived += moneyAmount((e as FeeWaivedEvent).amount);
  }
  return {
    cardId: c.card_id,
    name: c.display_name,
    short: cardShort(c.card_id, c.display_name),
    color: cardColor(c.card_id),
    status: c.verification_status,
    assumptionNote: meta?.note,
    discontinued: meta?.discontinued ?? false,
    net,
    monthly: moneyAmount(c.monthly_equivalent),
    gross,
    cardFees: moneyAmount(c.card_fees),
    foreignFees: moneyAmount(c.foreign_fees),
    feesWaived,
    points: Object.entries(c.evaluation.points_earned ?? {}).map(
      ([unit, amount]) => ({
        unit,
        amount,
      }),
    ),
    pointsValue: moneyAmount(c.evaluation.points_value),
    ruleTotals,
    pools,
    explanation: c.explanation.map((l) => l.text),
    rank: index + 1,
    gapToWinner: topNet - net,
    valuationConsistent,
    blockers,
  };
}

/** Why a card earned less than it could: reasons the engine recorded on
 * matched rules that paid nothing, with zero-capacity pools told apart. */
function countBlockers(c: CardComparison): Record<string, number> {
  const zeroPools: Record<string, Set<string>> = {};
  for (const p of c.evaluation.periods)
    for (const u of p.pools)
      if (moneyAmount(u.capacity) === 0)
        (zeroPools[p.period] ??= new Set()).add(u.pool_id);
  const out: Record<string, number> = {};
  for (const e of c.evaluation.trace) {
    if (e.event !== "rule_evaluated") continue;
    const t = e as RuleTrace;
    if (t.rewarded || !t.matched || !t.reason || !REASON_LABELS[t.reason])
      continue;
    const poolId = t.reward?.pool_id ?? null;
    const reason =
      t.reason === "pool_exhausted" &&
      poolId &&
      zeroPools[t.period]?.has(poolId)
        ? "pool_capacity_zero"
        : t.reason;
    out[reason] = (out[reason] ?? 0) + 1;
  }
  return out;
}

// ── item × card matrix ─────────────────────────────────────────────────

/** Machine reasons the engine records for matched-but-unrewarded rules. */
export const REASON_LABELS: Record<string, string> = {
  already_rewarded_by_other_rule: "다른 혜택과 중복 불가",
  eligible_transaction_count_exhausted: "횟수 한도",
  pool_exhausted: "통합한도 소진",
  /** UI refinement of pool_exhausted: the pool had zero capacity that month. */
  pool_capacity_zero: "전월 실적 미달 (한도 0)",
  period_cap_exhausted: "월 한도",
  spend_cap_exhausted: "결제금액 한도 소진",
  spend_requirement_not_met: "전월 실적 미달",
};

export interface MatrixCell {
  /** KRW value per month of everything this item earned on this card. */
  krwPerMonth: number;
  /** Per-month totals by reward unit ("KRW", "POINTS:mysh", …). */
  native: Record<string, number>;
  rewardedTx: number;
  totalTx: number;
  /** reason → number of rule evaluations that matched but earned nothing. */
  reasons: Record<string, number>;
  rules: string[];
}

export interface MatrixRow {
  itemId: string;
  cells: Record<string, MatrixCell>;
  bestCardId: string | null;
}

/** "<demand>-<YYYY>-<MM>-<k>" → "<demand>" (demand ids may contain hyphens). */
export function demandOfTransaction(txId: string): string {
  const parts = txId.split("-");
  return parts.length > 3 ? parts.slice(0, -3).join("-") : txId;
}

export function itemMatrix(
  r: ComparisonResult,
  items: PatternItem[],
  details: Record<string, CardDetail>,
  settings: PatternSettings,
): MatrixRow[] {
  const enabled = items.filter((i) => i.enabled);
  const rows: MatrixRow[] = enabled.map((i) => ({
    itemId: i.id,
    cells: {},
    bestCardId: null,
  }));
  const byId = Object.fromEntries(rows.map((row) => [row.itemId, row]));
  const months = Math.max(1, r.months);
  for (const c of r.cards) {
    const valuation = valuationFor(
      details[c.card_id],
      CARD_META[c.card_id]?.assumptions(settings) ?? [],
    );
    const cells: Record<string, MatrixCell> = {};
    for (const i of enabled)
      cells[i.id] = {
        krwPerMonth: 0,
        native: {},
        rewardedTx: 0,
        totalTx: Math.max(1, Math.floor(i.count)) * months,
        reasons: {},
        rules: [],
      };
    const rewardedTxIds: Record<string, Set<string>> = {};
    // period → pool → capacity, to tell "pool used up" from "pool was zero"
    const zeroPools: Record<string, Set<string>> = {};
    for (const p of c.evaluation.periods)
      for (const u of p.pools)
        if (moneyAmount(u.capacity) === 0)
          (zeroPools[p.period] ??= new Set()).add(u.pool_id);
    for (const e of c.evaluation.trace) {
      if (e.event !== "rule_evaluated") continue;
      const t = e as RuleTrace;
      const cell = cells[demandOfTransaction(t.transaction_id)];
      if (!cell) continue;
      if (t.rewarded && t.reward) {
        const [unit, amount] = Object.entries(t.reward.final_reward)[0] ?? [
          "KRW",
          0,
        ];
        cell.native[unit] = (cell.native[unit] ?? 0) + amount;
        const rate = valuation[unit];
        cell.krwPerMonth += rate === undefined ? 0 : amount * rate;
        if (!cell.rules.includes(t.rule_id)) cell.rules.push(t.rule_id);
        (rewardedTxIds[demandOfTransaction(t.transaction_id)] ??=
          new Set()).add(t.transaction_id);
      } else if (t.matched && t.reason && REASON_LABELS[t.reason]) {
        const poolId = t.reward?.pool_id ?? null;
        const reason =
          t.reason === "pool_exhausted" &&
          poolId &&
          zeroPools[t.period]?.has(poolId)
            ? "pool_capacity_zero"
            : t.reason;
        cell.reasons[reason] = (cell.reasons[reason] ?? 0) + 1;
      }
    }
    for (const [itemId, cell] of Object.entries(cells)) {
      cell.krwPerMonth /= months;
      for (const u of Object.keys(cell.native))
        cell.native[u] = (cell.native[u] ?? 0) / months;
      cell.rewardedTx = rewardedTxIds[itemId]?.size ?? 0;
      byId[itemId]!.cells[c.card_id] = cell;
    }
  }
  for (const row of rows) {
    // highlight the single best card of a row; ties (including "nothing") get none
    const values = Object.entries(row.cells).map(([cardId, cell]) => ({
      cardId,
      v: cell.krwPerMonth,
    }));
    const max = Math.max(0, ...values.map((x) => x.v));
    const winners = values.filter((x) => x.v > 0 && Math.abs(x.v - max) < 1e-9);
    row.bestCardId = winners.length === 1 ? winners[0]!.cardId : null;
  }
  return rows;
}
