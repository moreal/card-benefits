/** Subset of the API payload shapes the UI renders. Money is `{ KRW: 300000 }`. */
export type Money = Record<string, number>;

export interface VersionInfo {
  engine_version: string;
  surface_dsl_version: number;
  core_semantics_version: number;
  compiler_version: string;
}

export interface Unresolved {
  path: string;
  reason: string;
  candidates: string[];
}

export interface Assumption {
  path: string;
  value: unknown;
  note?: string;
}

/** A card reference as accepted by /compare, /optimize, /analyze/range. */
export type CardRef = string | { card_id: string; assumptions: Assumption[] };

export interface CardSummary {
  card_id: string;
  display_name: string;
  issuer: string | null;
  verification_status: string | null;
  compiled: boolean;
  needs_assumptions: boolean;
  unresolved: Unresolved[];
  source_status: "current" | "outdated_or_missing_source";
}

export interface Provenance {
  source_id: string;
  locator: string;
  excerpt: string | null;
  status: string;
}

export interface EligibleTransactions {
  period: string;
  max_count: number | { tiered: unknown };
  selection: string | { unresolved: unknown };
}

export interface SpendCapLimit {
  period: string;
  max: unknown;
}

export interface SurfaceBenefit {
  id: string;
  display_name: string | null;
  when: unknown;
  reward: Record<string, unknown>;
  limits: {
    per_transaction_reward: Money | null;
    per_period_reward: { period: string; max: Money } | null;
    /** 결제금액 기준 한도 (decisions 0024/0026): one cap or a list, and the
     * max is a fixed Money or {tiered: {metric, tiers}}. Omitted pre-0024. */
    per_period_transaction_amount?: SpendCapLimit | SpendCapLimit[] | null;
    /** One limit or several (e.g. 일 1회 + 월 5회); counts may be tiered objects. */
    eligible_transactions: EligibleTransactions | EligibleTransactions[] | null;
  } | null;
  consumes_pool: string | null;
  provenance: Provenance[];
}

export interface SurfaceFee {
  id: string;
  display_name: string | null;
  kind: string;
  amount: Money | null;
  rate: number | null;
  provenance: Provenance[];
}

export interface SurfaceSource {
  id: string;
  url: string;
  fetched_at: string | null;
  content_hash: string | null;
  snapshot_path: string | null;
}

export interface CardDetail {
  card_id: string;
  surface: {
    card: { id: string; display_name: string; issuer: string | null };
    sources: SurfaceSource[];
    benefits: SurfaceBenefit[];
    fees: SurfaceFee[];
    benefit_pools: {
      id: string;
      display_name: string | null;
      capacity: unknown;
      provenance: Provenance[];
    }[];
    unmodeled_clauses: { id: string; summary: string }[];
  };
  program: {
    version: { card_program_version: string; source_snapshot_ids: string[] };
  } | null;
  compile_errors: unknown[];
  verification_status: string | null;
  needs_assumptions: boolean;
  unresolved: Unresolved[];
  source_status: "current" | "outdated_or_missing_source";
  provenance_issues: { path: string; source_id: string; kind: string }[];
}

export interface Demand {
  id: string;
  display_name: string | null;
  recurrence: unknown;
  day_of_month: number;
  /** Local approval time "HH:MM" (issuer zone); the engine defaults to 12:00. */
  time_of_day?: string;
  /** monday … sunday: purchases are moved to the nearest such date (decision 0016). */
  weekday?: string | null;
  amount:
    | Money
    | { required_range: { min: Money; max: Money } }
    | { optional_up_to: Money };
  merchant: string;
  category: string | null;
  channel: string;
  geography: string;
  attributes: string[];
  alternatives: {
    id: string;
    geography: string;
    amount: Money;
    default: boolean;
  }[];
  card: string | null;
  flexibility: {
    batching: {
      allowed: boolean;
      current_batches: number;
      min_batches: number;
      max_batches: number;
    };
    date_window: { days: number };
    card_assignment: { allowed: boolean };
  };
}

export interface Scenario {
  scenario_version: number;
  id: string | null;
  description: string | null;
  horizon: { start_month: string; months: number };
  warmup_months: number;
  posting_lag_days: number;
  prior_metrics: Record<string, Record<string, Money>>;
  fx_quotes: {
    base: string;
    quote: string;
    rate: number;
    source: string;
    snapshot_id: string | null;
  }[];
  fee_mode: string;
  card_anniversary: string | null;
  cards_owned: string[];
  cards_considered: string[];
  fixed_demands: Demand[];
  flexible_demands: Demand[];
}

export interface ExplanationLine {
  kind: string;
  text: string;
}

export interface RuleTrace {
  event: "rule_evaluated";
  transaction_id: string;
  rule_id: string;
  period: string;
  matched: boolean;
  rewarded: boolean;
  reason?: string;
  reward?: {
    final_reward: Money;
    raw_reward: Money;
    base_amount: Money;
    pool_id?: string | null;
    pool_remaining_before: Money | null;
    selection: { position: number; limit: number } | null;
  };
  selection?: { position: number; limit: number };
}

/** A rate-based fee skipped because the period's metric met the fee's gate. */
export interface FeeWaivedEvent {
  event: "transaction_fee_waived";
  transaction_id: string;
  fee_id: string;
  kind: string;
  amount: Money;
  metric_id: string;
  metric_value: Money;
  threshold: Money;
}

export type TraceEvent =
  RuleTrace | FeeWaivedEvent | { event: string; [k: string]: unknown };

export interface PeriodSummary {
  period: string;
  gross_rewards: Money;
  discounts: Money;
  cashback: Money;
  rule_totals: Record<string, Money>;
  pools: { pool_id: string; used: Money; capacity: Money }[];
}

export interface Evaluation {
  gross_rewards: Money;
  points_earned?: Record<string, number>;
  points_value?: Money;
  card_fees: Money;
  foreign_fees: Money;
  net_card_value: Money;
  periods: PeriodSummary[];
  trace: TraceEvent[];
  meta: {
    verification_status: string;
    card_program_version: string;
    assumptions: unknown[];
    scenario_hash: string;
  };
}

export interface CardComparison {
  card_id: string;
  display_name: string;
  verification_status: string;
  gross_rewards: Money;
  card_fees: Money;
  foreign_fees: Money;
  net_value: Money;
  monthly_equivalent: Money;
  explanation: ExplanationLine[];
  evaluation: Evaluation;
}

export interface ComparisonResult {
  cards: CardComparison[];
  winner: string | null;
  advantage: Money | null;
  months: number;
  fee_mode: string;
  explanation: ExplanationLine[];
}

export interface StrategyStep {
  demand: string;
  kind: string;
  from: string;
  to: string;
  text: string;
}

export interface OptimizationResult {
  baseline: { net_value: Money; plan: unknown[] };
  best: {
    net_value: Money;
    plan: unknown[];
    cards: { card_id: string; net_value: Money }[];
  };
  improvement: Money;
  improvement_per_month: Money;
  plans_evaluated: number;
  strategy: StrategyStep[];
  demand_conserved: boolean;
  explanation: string[];
}

export interface Sample {
  x: Money;
  y: Money | null;
  net: Record<string, { min: Money; max: Money }>;
  winner: string | null;
}

export interface Interval {
  from: Money;
  to: Money;
  winner: string | null;
  min_advantage: Money;
  max_advantage: Money;
  samples: Sample[];
  note: string;
}

export interface RangeResult {
  parameter: { demand: string; from: Money; to: Money };
  intervals: Interval[];
  breakpoints: Money[];
  other_monthly_spend: Money;
  shape_assumption: string;
  evaluations: number;
  cards: string[];
}

export interface Cell {
  x: [Money, Money];
  y: [Money, Money];
  winner: string | null;
  min_advantage: Money;
  max_advantage: Money;
}

export interface Range2DResult {
  x: { demand: string; from: Money; to: Money };
  y: { demand: string; from: Money; to: Money };
  cells: Cell[];
  shape_assumption: string;
  evaluations: number;
  cards: string[];
}

export interface CardVersionSummary {
  card_program_version: string;
  current: boolean;
  path: string;
  verification_status: string | null;
  compiled: boolean;
  effective_from: string | null;
  effective_until: string | null;
  source_snapshot_ids: string[];
}

// ── /portfolio ─────────────────────────────────────────────────────────

export interface PortfolioOptionResult {
  cards: { card_id: string; net_value: Money }[];
  assignment: { demand: string; card_id: string }[];
  net_value: Money;
  exhaustive: boolean;
}

export interface PortfolioResult {
  best: PortfolioOptionResult;
  runners_up: PortfolioOptionResult[];
  single_best: PortfolioOptionResult;
  improvement: Money;
  pairs_evaluated: number;
  evaluations: number;
}
