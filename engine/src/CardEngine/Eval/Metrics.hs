-- | Spend metric computation (ARCHITECTURE.md §11). Pure functions of the
-- program, environment, and ledger; independent of reward state.
module CardEngine.Eval.Metrics
  ( computeMetric
  , computeMetrics
  ) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Normalize
import CardEngine.Eval.Trace (MetricSource (..), MetricTrace (..))
import CardEngine.Surface.Types (RefundPolicy (..))
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (Reversal (..))
import CardEngine.Types.Money
import CardEngine.Types.Predicate (PredicateEnv (..), evalPredicate)
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Foldable (foldlM)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map

-- | Value of a metric for the evaluated month (the window resolves the
-- measured month).
computeMetric :: CoreProgram -> EvalEnvironment -> NormalizedLedger -> SpendMetric -> MonthKey -> Either EvalError MetricTrace
computeMetric p env nl m evaluated = do
  ledgerValue <- foldlM addTx (zeroMoney cur) (nlAllPurchases nl)
  let override = Map.lookup (metricId m) (envMetricOverrides env) >>= Map.lookup measured
  pure
    MetricTrace
      { mtMetric = metricId m
      , mtMeasuredMonth = measured
      , mtValue = maybe ledgerValue id override
      , mtSource = maybe FromLedger (const FromEnvironment) override
      , mtLedgerValue = ledgerValue
      }
  where
    cur = cpBillingCurrency p
    tz = cpTimezone p
    measured = windowMonth (metricWindow m) evaluated

    addTx acc t = do
      matches <- either (Left . PredicateFailure (txId t)) Right (evalPredicate (PredicateEnv (cpMerchantGroups p) (cpTimezone p)) (metricPredicate m) t)
      if not matches
        then Right acc
        else do
          let basis = metricDateBasis m (txGeography t)
          instant <- maybe (Left (MissingTransactionDate (txId t) basis)) Right (dateFor basis t)
          let txMonth = monthKeyOf tz instant
              amount = txBilledAmount t
          contribution <- case Map.lookup (txId t) (nlReversalOf nl) of
            Nothing -> Right (if txMonth == measured then amount else zeroMoney cur)
            Just r -> do
              let revMonth = monthKeyOf tz (revOccurredAt r)
              if revMonth == txMonth
                then -- every policy nets to zero inside one month
                  Right (zeroMoney cur)
                else case metricRefundPolicy m of
                  Nothing -> Left (UnsupportedReversal (revId r) (txId t) (MetricRefundPolicyUnspecified (metricId m)))
                  Just RemoveFromOriginalPeriod -> Right (zeroMoney cur)
                  Just SubtractInRefundPeriod ->
                    Right $
                      (if txMonth == measured then amount else zeroMoney cur)
                        `minus` (if revMonth == measured then amount else zeroMoney cur)
          either (Left . InternalCurrencyError "metric sum") Right (addMoney acc contribution)

    minus a b = Money (moneyCurrency a) (moneyMinorUnits a - moneyMinorUnits b)

computeMetrics :: CoreProgram -> EvalEnvironment -> NormalizedLedger -> MonthKey -> Either EvalError (Map MetricId MetricTrace)
computeMetrics p env nl month =
  Map.traverseWithKey (\_ m -> computeMetric p env nl m month) (cpMetrics p)
