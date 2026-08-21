-- | Candidate breakpoints of a card program (ARCHITECTURE.md §32): the
-- amounts at which a piecewise rule can change behaviour.
module CardEngine.Analyze.Breakpoints
  ( Breakpoints (..)
  , programBreakpoints
  ) where

import CardEngine.Core.Program
import CardEngine.Types.Ids (MetricId)
import CardEngine.Types.Money
import CardEngine.Types.Predicate (predicateMoney)
import CardEngine.Types.Time (Period (..))
import Data.List (nub, sortOn)
import Data.Map.Strict qualified as Map
import Data.Ratio (denominator, numerator)

data Breakpoints = Breakpoints
  { bkMetric :: [(MetricId, Money)]
  -- ^ Metric-space thresholds (e.g. tier boundaries), per metric.
  , bkTransaction :: [Money]
  -- ^ Transaction-amount thresholds: where a per-transaction cap starts to
  -- bind (cap / rate), where a fixed discount stops being limited by the
  -- billed amount, and amount_at_least predicates.
  , bkPeriod :: [Money]
  -- ^ Per-rule period caps expressed as monthly eligible amounts (cap / rate).
  }
  deriving stock (Eq, Show)

programBreakpoints :: CoreProgram -> Breakpoints
programBreakpoints p =
  Breakpoints
    { bkMetric =
        nub
          ( [ (m, tierMinInclusive t)
            | pool <- Map.elems (cpPools p)
            , TieredCapacity m tiers <- [bpCapacity pool]
            , t <- tiers
            ]
              <> [(m, amt) | r <- cpRules p, Just (MetricAtLeast m amt) <- [brGate r]]
              -- tiered spend caps change the eligible amount at their bounds (0026)
              <> [ (m, bound)
                 | r <- cpRules p
                 , sc <- brSpendCaps r
                 , TieredSpendMax m tiers <- [scMax sc]
                 , t <- tiers
                 , bound <- tierMinInclusive t : maybe [] pure (tierMaxExclusive t)
                 ]
              -- by-metric reward tiers change the rate at their bounds (0024)
              <> [ (m, bound)
                 | r <- cpRules p
                 , (m, ts) <- metricTiersOf (brReward r)
                 , t <- ts
                 , bound <- rtMinInclusive t : maybe [] pure (rtMaxExclusive t)
                 ]
          )
    , bkTransaction = sortMoney (nub (concatMap txPoints (cpRules p)))
    , bkPeriod = sortMoney (nub (concatMap periodPoints (cpRules p)))
    }
  where
    cur = cpBillingCurrency p
    sortMoney = sortOn moneyMinorUnits
    txPoints r =
      [ceilDiv cap rate | Just rate <- [rateOf (brReward r)], Just cap <- [brPerTransactionCap r], unRate rate > 0]
        <> [ceilDiv cap (rtRate t) | ts <- tiersOf (brReward r), t <- ts, Just cap <- [brPerTransactionCap r], unRate (rtRate t) > 0]
        <> [ceilDiv cap (rtRate t) | (_, ts) <- metricTiersOf (brReward r), t <- ts, Just cap <- [brPerTransactionCap r], unRate (rtRate t) > 0]
        <> concat [rtMinInclusive t : maybe [] pure (rtMaxExclusive t) | ts <- tiersOf (brReward r), t <- ts]
        <> [m | FixedDiscount m <- [brReward r]]
        <> [m | FixedCashback m <- [brReward r]]
        <> predicateMoney (brPredicate r)
    tiersOf = \case
      PercentageOffByAmount ts -> [ts]
      PointsRateByAmount _ ts -> [ts]
      _ -> []
    metricTiersOf = \case
      PercentageOffByMetric m ts -> [(m, ts)]
      PointsRateByMetric _ m ts -> [(m, ts)]
      _ -> []
    periodPoints r =
      [ceilDiv (pcMax pc) rate | Just rate <- [rateOf (brReward r)], Just pc <- [brPeriodCap r], unRate rate > 0]
        -- a period cap on a by-metric rule binds at cap/rate for whichever
        -- tier rate is in force; sweep every candidate boundary (0024)
        <> [ceilDiv (pcMax pc) (rtRate t) | (_, ts) <- metricTiersOf (brReward r), t <- ts, Just pc <- [brPeriodCap r], unRate (rtRate t) > 0]
        -- a spend cap is itself a monthly eligible-amount threshold; a
        -- tiered maximum contributes each tier's amount (decision 0026)
        <> concat
          [ case scMax sc of
              FixedSpendMax m -> [m]
              TieredSpendMax _ tiers -> map tierValue tiers
          | sc <- brSpendCaps r
          , scPeriod sc == CalendarMonth
          ]
    rateOf = \case
      PercentageOff rate -> Just rate
      PointsRate _ rate -> Just rate
      _ -> Nothing
    -- smallest amount whose reward reaches the cap
    ceilDiv (Money _ cap) (Rate r) =
      let q = fromInteger cap / r :: Rational
       in Money cur ((numerator q + denominator q - 1) `div` denominator q)
