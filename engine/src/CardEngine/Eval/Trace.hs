-- | Explanation trace (ARCHITECTURE.md §22). Every evaluated transaction is
-- explainable, matched or not; the UI renders these without reverse
-- engineering the engine.
module CardEngine.Eval.Trace
  ( TraceEvent (..)
  , MetricSource (..)
  , MetricTrace (..)
  , PoolCapacityTrace (..)
  , SelectionTrace (..)
  , RewardDetail (..)
  , ZeroReason (..)
  , RuleOutcome (..)
  , outcomeReason
  , RuleTrace (..)
  , SkipReason (..)
  , traceRewardDelta
  ) where

import CardEngine.Core.Program (AppliedAssumption, Reward, RewardKind)
import CardEngine.Surface.Types (ReversalHandling, SelectionPolicy)
import CardEngine.Types.Ids
import CardEngine.Types.Money (Money)
import CardEngine.Types.Time (MonthKey, Period)
import Data.Aeson (ToJSON (..), Value (..), object, (.=))
import Data.Aeson.Key (Key)
import Data.Aeson.KeyMap qualified as KM
import Data.Text (Text)

data MetricSource = FromLedger | FromEnvironment
  deriving stock (Eq, Show)

instance ToJSON MetricSource where
  toJSON = \case
    FromLedger -> "from_ledger"
    FromEnvironment -> "from_environment"

data MetricTrace = MetricTrace
  { mtMetric :: MetricId
  , mtMeasuredMonth :: MonthKey
  , mtValue :: Money
  , mtSource :: MetricSource
  , mtLedgerValue :: Money
  -- ^ Value computed from the ledger even when an override won.
  }
  deriving stock (Eq, Show)

instance ToJSON MetricTrace where
  toJSON m =
    object
      [ "metric_id" .= mtMetric m
      , "measured_month" .= mtMeasuredMonth m
      , "value" .= mtValue m
      , "source" .= mtSource m
      , "ledger_value" .= mtLedgerValue m
      ]

data PoolCapacityTrace = PoolCapacityTrace
  { pctPool :: PoolId
  , pctCapacity :: Money
  }
  deriving stock (Eq, Show)

instance ToJSON PoolCapacityTrace where
  toJSON p = object ["pool_id" .= pctPool p, "capacity" .= pctCapacity p]

data SelectionTrace = SelectionTrace
  { stPolicy :: SelectionPolicy
  , stPosition :: Int
  -- ^ 1-based position among rewarded transactions of this rule in the period.
  , stLimit :: Int
  , stPeriod :: Period
  }
  deriving stock (Eq, Show)

instance ToJSON SelectionTrace where
  toJSON s = object ["policy" .= stPolicy s, "position" .= stPosition s, "limit" .= stLimit s, "period" .= stPeriod s]

data ZeroReason
  = -- | The reward formula itself yields nothing (zero base, or a
    -- percentage that rounds to zero).
    RawRewardZero
  | PeriodCapExhausted
  | PoolExhausted
  | -- | The rule's per-period eligible transaction amount is used up
    -- (결제금액 기준 한도, decision 0024).
    SpendCapExhausted
  deriving stock (Eq, Show)

instance ToJSON ZeroReason where
  toJSON = \case
    RawRewardZero -> "raw_reward_zero"
    PeriodCapExhausted -> "period_cap_exhausted"
    PoolExhausted -> "pool_exhausted"
    SpendCapExhausted -> "spend_cap_exhausted"

data RewardDetail = RewardDetail
  { rdKind :: RewardKind
  , rdReward :: Reward
  , rdBaseAmount :: Money
  , rdRawReward :: Money
  , rdPerTransactionCap :: Maybe Money
  , rdAfterTransactionCap :: Money
  , rdPeriodCapRemainingBefore :: Maybe Money
  , rdAfterPeriodCap :: Money
  , rdPool :: Maybe PoolId
  , rdPoolRemainingBefore :: Maybe Money
  , rdPoolConsumed :: Maybe Money
  , rdSpendCapRemainingBefore :: Maybe Money
  -- ^ Remaining eligible transaction amount before this transaction, when
  -- the rule has a spend cap (decision 0024).
  , rdEligibleBase :: Maybe Money
  -- ^ The clamped amount actually rewarded, when the rule has a spend cap.
  , rdFinalReward :: Money
  , rdSelection :: Maybe SelectionTrace
  -- ^ The monthly count limit's position (kept for readers of the
  -- documented trace shape); all limits are in 'rdSelections'.
  , rdSelections :: [SelectionTrace]
  }
  deriving stock (Eq, Show)

instance ToJSON RewardDetail where
  toJSON d =
    object $
      [ "kind" .= rdKind d
      , "reward" .= rdReward d
      , "base_amount" .= rdBaseAmount d
      , "raw_reward" .= rdRawReward d
      , "per_transaction_cap" .= rdPerTransactionCap d
      , "after_transaction_cap" .= rdAfterTransactionCap d
      , "period_cap_remaining_before" .= rdPeriodCapRemainingBefore d
      , "after_period_cap" .= rdAfterPeriodCap d
      , "pool_id" .= rdPool d
      , "pool_remaining_before" .= rdPoolRemainingBefore d
      , "pool_consumed" .= rdPoolConsumed d
      , "final_reward" .= rdFinalReward d
      , "selection" .= rdSelection d
      , "selections" .= rdSelections d
      ]
        -- spend-cap fields only when the rule has one, so pre-0024 traces
        -- keep their documented shape byte for byte
        <> maybe [] (\m -> ["spend_cap_remaining_before" .= m]) (rdSpendCapRemainingBefore d)
        <> maybe [] (\m -> ["eligible_base" .= m]) (rdEligibleBase d)

data RuleOutcome
  = NotMatched
  | GateNotMet MetricId Money Money
  | ExcludedByStacking RuleId
  | CountExhausted SelectionTrace
  | ZeroReward ZeroReason RewardDetail
  | Rewarded RewardDetail
  deriving stock (Eq, Show)

data RuleTrace = RuleTrace
  { rtTransaction :: TransactionId
  , rtRule :: RuleId
  , rtPeriod :: MonthKey
  , rtOutcome :: RuleOutcome
  }
  deriving stock (Eq, Show)

-- | Machine-readable reason for a non-rewarded outcome (the JSON @reason@).
outcomeReason :: RuleOutcome -> Maybe Text
outcomeReason = \case
  NotMatched -> Just "not_matched"
  GateNotMet{} -> Just "spend_requirement_not_met"
  ExcludedByStacking _ -> Just "already_rewarded_by_other_rule"
  CountExhausted _ -> Just "eligible_transaction_count_exhausted"
  ZeroReward z _ -> Just $ case z of
    RawRewardZero -> "raw_reward_zero"
    PeriodCapExhausted -> "period_cap_exhausted"
    PoolExhausted -> "pool_exhausted"
    SpendCapExhausted -> "spend_cap_exhausted"
  Rewarded _ -> Nothing

instance ToJSON RuleTrace where
  toJSON r =
    object $
      [ "transaction_id" .= rtTransaction r
      , "rule_id" .= rtRule r
      , "period" .= rtPeriod r
      , "matched" .= matched
      , "rewarded" .= rewarded
      ]
        <> maybe [] (\reason -> ["reason" .= reason]) (outcomeReason (rtOutcome r))
        <> details
    where
      (matched, rewarded, details) = case rtOutcome r of
        NotMatched -> (False, False, [])
        GateNotMet m v t -> (True, False, ["metric_id" .= m, "metric_value" .= v, "threshold" .= t])
        ExcludedByStacking by -> (True, False, ["rewarded_by" .= by])
        CountExhausted s -> (True, False, ["selection" .= s])
        ZeroReward _ d -> (True, False, ["reward" .= d])
        Rewarded d -> (True, True, ["reward" .= d])

data SkipReason
  = OutsideAnalysisPeriod
  deriving stock (Eq, Show)

instance ToJSON SkipReason where
  toJSON OutsideAnalysisPeriod = "outside_analysis_period"

data TraceEvent
  = AssumptionApplied AppliedAssumption
  | TransactionRemovedByReversal TransactionId ReversalId MonthKey ReversalHandling
  | PeriodOpened MonthKey [MetricTrace] [PoolCapacityTrace]
  | TransactionSkipped TransactionId SkipReason
  | RuleEvaluated RuleTrace
  | Clawback TransactionId ReversalId MonthKey RuleId Money
  | ClawbackWithoutRecordedReward TransactionId ReversalId MonthKey
  | PeriodClosed MonthKey Money [(PoolId, Money, Money)]
  | FeeCharged FeeId Text Money Int
  | TransactionFeeCharged TransactionId FeeId Text Money
  | -- | A rate-based fee that would have been charged but was waived because
    -- the period's metric met the fee's gate (fee id, kind, waived amount,
    -- metric, metric value, threshold).
    TransactionFeeWaived TransactionId FeeId Text Money MetricId Money Money
  | -- | Billed amount derived from the original amount with an explicit quote.
    FxApplied TransactionId Money Money Rational Text (Maybe Text)
  deriving stock (Eq, Show)

instance ToJSON TraceEvent where
  toJSON = \case
    AssumptionApplied a -> tagged "assumption_applied" ["assumption" .= a]
    TransactionRemovedByReversal t r m h -> tagged "transaction_removed_by_reversal" ["transaction_id" .= t, "reversal_id" .= r, "period" .= m, "handling" .= h]
    PeriodOpened m metrics pools -> tagged "period_opened" ["period" .= m, "metrics" .= metrics, "pool_capacities" .= pools]
    TransactionSkipped t why -> tagged "transaction_skipped" ["transaction_id" .= t, "reason" .= why]
    RuleEvaluated rt -> mergeTag "rule_evaluated" (toJSON rt)
    Clawback t r m rule amt -> tagged "clawback" ["transaction_id" .= t, "reversal_id" .= r, "period" .= m, "rule_id" .= rule, "amount" .= amt]
    ClawbackWithoutRecordedReward t r m -> tagged "clawback_without_recorded_reward" ["transaction_id" .= t, "reversal_id" .= r, "period" .= m]
    PeriodClosed m total pools -> tagged "period_closed" ["period" .= m, "gross_rewards" .= total, "pools" .= [object ["pool_id" .= p, "used" .= u, "capacity" .= c] | (p, u, c) <- pools]]
    FeeCharged f kind amt n -> tagged "fee_charged" ["fee_id" .= f, "kind" .= kind, "amount" .= amt, "occurrences" .= n]
    TransactionFeeCharged t f kind amt -> tagged "transaction_fee_charged" ["transaction_id" .= t, "fee_id" .= f, "kind" .= kind, "amount" .= amt]
    TransactionFeeWaived t f kind amt m v thr -> tagged "transaction_fee_waived" ["transaction_id" .= t, "fee_id" .= f, "kind" .= kind, "amount" .= amt, "metric_id" .= m, "metric_value" .= v, "threshold" .= thr]
    FxApplied t original billed rate source snapshot ->
      tagged "fx_applied" ["transaction_id" .= t, "original_amount" .= original, "billed_amount" .= billed, "rate" .= (fromRational rate :: Double), "source" .= source, "fx_snapshot_id" .= snapshot]
    where
      tagged :: Text -> [(Key, Value)] -> Value
      tagged t kvs = object (("event" .= t) : kvs)
      mergeTag :: Text -> Value -> Value
      mergeTag t v = case v of
        Object o -> Object (KM.insert "event" (toJSON t) o)
        other -> other

-- | Signed reward money contributed by a trace event (for the
-- evaluation/trace consistency property).
traceRewardDelta :: TraceEvent -> Maybe Money
traceRewardDelta = \case
  RuleEvaluated (RuleTrace _ _ _ (Rewarded d)) -> Just (rdFinalReward d)
  Clawback _ _ _ _ amt -> Just amt
  _ -> Nothing
