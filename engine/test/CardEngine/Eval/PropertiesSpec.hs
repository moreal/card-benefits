-- | Property-based invariants (ARCHITECTURE.md §39) and a differential test
-- against a deliberately boring reference evaluator (§40).
module CardEngine.Eval.PropertiesSpec (spec) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (encode)
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import EvalTestUtil
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck
import TestUtil (inst)

-- | Program under test: two pooled rules (one counted and capped, one fixed),
-- a metric-gated rule, tiered capacity, same-month restore reversals.
richCard :: CoreProgram
richCard =
  programFromYaml $
    simpleCardHeader
      <> [ "  benefit_stacking: exclusive_first_rewarded"
         , "  reversal_policy: {same_period: restore_original_period, later_period: restore_original_period}"
         , "spend_metrics:"
         , "  - {id: prev, window: previous_calendar_month, date_basis: occurred_date, refund_policy: remove_from_original_period}"
         , "benefit_pools:"
         , "  - id: pool"
         , "    period: calendar_month"
         , "    capacity:"
         , "      tiered:"
         , "        metric: prev"
         , "        tiers:"
         , "          - {min_inclusive: {KRW: 300000}, max_exclusive: {KRW: 600000}, value: {KRW: 10000}}"
         , "          - {min_inclusive: {KRW: 600000}, value: {KRW: 20000}}"
         , "    allocation: by_transaction_chronology"
         , "benefits:"
         , "  - id: a"
         , "    when: {merchant: a-shop}"
         , "    reward: {percentage_off: 0.10}"
         , "    limits:"
         , "      per_transaction_reward: {KRW: 5000}"
         , "      per_period_reward: {period: calendar_month, max: {KRW: 8000}}"
         , "      eligible_transactions: {period: calendar_month, max_count: 2, selection: chronological}"
         , "    consumes_pool: pool"
         , "  - id: b"
         , "    when: {merchant: b-shop}"
         , "    reward: {fixed_discount: {KRW: 3000}}"
         , "    consumes_pool: pool"
         , "  - id: gated"
         , "    when: {any_of: [{merchant: g-shop}, {merchant: a-shop}]}"
         , "    reward: {percentage_off: 0.01}"
         , "    requires: {metric_at_least: {metric: prev, amount: {KRW: 300000}}}"
         ]

-- | Rules of 'richCard' with a per-transaction cap / count limit.
capA, countA :: Integer
capA = 5000
countA = 2

newtype RandomLedger = RandomLedger [LedgerEvent]
  deriving stock (Show)

instance Arbitrary RandomLedger where
  arbitrary = do
    n <- chooseInt (0, 25)
    txs <- mapM genTx [1 .. n]
    -- same-month reversals of a few purchases
    revs <- concat <$> mapM genRev txs
    pure (RandomLedger (map PurchasePosted txs <> revs))
    where
      genTx :: Int -> Gen Transaction
      genTx i = do
        month <- elements [2, 3, 4 :: Int]
        day <- chooseInt (1, 28)
        hour <- elements [9, 9, 12, 18] -- deliberate ties
        merchant <- elements ["a-shop", "b-shop", "g-shop", "other"]
        amount <- frequency [(3, chooseInteger (0, 60000)), (2, chooseInteger (60000, 400000)), (1, pure 0)]
        pure (purchase ("t" <> show i) (stamp month day hour) merchant amount)
      genRev :: Transaction -> Gen [LedgerEvent]
      genRev t = do
        doIt <- frequency [(5, pure False), (1, pure True)]
        if not doIt
          then pure []
          else do
            let occurred = txOccurredAt t
                (MonthKey y m) = monthKeyOf kstOffset occurred
            day <- chooseInt (1, 28)
            let when' = stamp m day 20
                revInstant = inst when'
            -- keep the reversal after the purchase (same month, later day/hour) or skip
            pure [PurchaseReversed (Reversal (ReversalId ("r-" <> unTransactionId (txId t))) (txId t) revInstant Nothing) | revInstant > occurred, y == 2025]
      stamp :: Int -> Int -> Int -> String
      stamp m d h = "2025-" <> pad m <> "-" <> pad d <> "T" <> pad h <> ":00:00+09:00"
      pad n = (if n < 10 then "0" else "") <> show n

env :: EvalEnvironment
env = mkEnv (2025, 3) (2025, 4)

spec :: Spec
spec = describe "evaluator properties" $ modifyMaxSuccess (const 300) $ do
  prop "determinism: identical inputs give byte-identical results" $ \(RandomLedger evs) ->
    encode (evaluate env richCard (ledgerOf evs)) === encode (evaluate env richCard (ledgerOf evs))
  prop "stable ordering: the input order of ledger events does not matter" $ \(RandomLedger evs) (Positive seed) ->
    let shuffled = map snd (sortOn fst (zip (pseudoRandom seed (length evs)) evs))
     in encode (evaluate env richCard (ledgerOf shuffled)) === encode (evaluate env richCard (ledgerOf evs))
  prop "pool safety: pool consumption never exceeds capacity" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
     in conjoin [moneyMinorUnits (puUsed u) <= moneyMinorUnits (puCapacity u) && moneyMinorUnits (puUsed u) >= 0 | p <- evPeriods e, u <- psPools p]
  prop "per-transaction cap safety: rule a never pays more than its cap or the billed amount" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
     in conjoin
          [ moneyMinorUnits (rdFinalReward d) <= capA && moneyMinorUnits (rdFinalReward d) <= moneyMinorUnits (rdBaseAmount d)
          | RuleEvaluated rt <- evTrace e
          , rtRule rt == RuleId "a"
          , Rewarded d <- [rtOutcome rt]
          ]
  prop "count safety: rule a rewards at most 2 transactions per month" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
        perMonth = Map.fromListWith (+) [(rtPeriod rt, 1 :: Int) | RuleEvaluated rt <- evTrace e, rtRule rt == RuleId "a", Rewarded _ <- [rtOutcome rt]]
     in conjoin [n <= fromIntegral countA | n <- Map.elems perMonth]
  prop "period cap safety: rule a never pays more than 8,000 per month" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
     in conjoin [maybe True ((<= 8000) . moneyMinorUnits) (Map.lookup (RuleId "a") (psRuleTotals p)) | p <- evPeriods e]
  prop "trace consistency: sum of trace reward deltas equals gross rewards" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
     in sum (map moneyMinorUnits (mapMaybe traceRewardDelta (evTrace e))) === moneyMinorUnits (evGrossRewards e)
  prop "period totals add up to the gross reward" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
     in sum (map (moneyMinorUnits . psGrossRewards) (evPeriods e)) === moneyMinorUnits (evGrossRewards e)
  prop "exclusive stacking: no transaction is rewarded by two rules" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
        perTx = Map.fromListWith (+) [(rtTransaction rt, 1 :: Int) | RuleEvaluated rt <- evTrace e, Rewarded _ <- [rtOutcome rt]]
     in conjoin [n <= 1 | n <- Map.elems perTx]
  prop "every purchase inside the period is explained for every rule" $ \(RandomLedger evs) ->
    let e = evalOkWith env richCard (ledgerOf evs)
        inPeriod = [txId t | PurchasePosted t <- evs, let m = monthKeyOf kstOffset (txOccurredAt t), m >= MonthKey 2025 3, m <= MonthKey 2025 4, not (reversedIn evs t)]
        traced tid = length [() | RuleEvaluated rt <- evTrace e, rtTransaction rt == tid]
     in conjoin [traced tid === length (cpRules richCard) | tid <- inPeriod]

  describe "differential test against a reference evaluator" $
    prop "matches the boring reference on the simple subset (percentage, per-tx cap, one monthly cap)" $ \(RandomLedger evs) ->
      let purchases = [t | PurchasePosted t <- evs]
          expected = referenceEvaluate purchases
          e = evalOkWith env simpleCard (ledgerOf (map PurchasePosted purchases))
       in moneyMinorUnits (evGrossRewards e) === expected
  where
    reversedIn evs t = not (null [() | PurchaseReversed r <- evs, revReverses r == txId t])

-- | Simple subset program: 10% on a-shop, ₩5,000 per transaction, ₩12,000 per month.
simpleCard :: CoreProgram
simpleCard =
  programFromYaml $
    simpleCardHeader
      <> [ "benefits:"
         , "  - id: a"
         , "    when: {merchant: a-shop}"
         , "    reward: {percentage_off: 0.10}"
         , "    limits:"
         , "      per_transaction_reward: {KRW: 5000}"
         , "      per_period_reward: {period: calendar_month, max: {KRW: 12000}}"
         ]

-- | Deliberately boring reference: group by month, walk in date order, apply
-- caps with plain arithmetic. Only used in tests.
referenceEvaluate :: [Transaction] -> Integer
referenceEvaluate txs = sum (map monthTotal months)
  where
    inRange t = let m = monthKeyOf kstOffset (txOccurredAt t) in m >= MonthKey 2025 3 && m <= MonthKey 2025 4
    eligible = sortOn (\t -> (txOccurredAt t, txId t)) [t | t <- txs, inRange t, merchantId (txMerchant t) == MerchantId "a-shop"]
    months = Map.elems (Map.fromListWith (flip (<>)) [(monthKeyOf kstOffset (txOccurredAt t), [t]) | t <- eligible])
    monthTotal = go 0
      where
        go acc [] = acc
        go acc (t : rest) =
          let raw = moneyMinorUnits (txBilledAmount t) `div` 10
              capped = min raw 5000
              granted = min capped (12000 - acc)
           in go (acc + granted) rest

-- | Cheap deterministic pseudo-random keys for shuffling.
pseudoRandom :: Int -> Int -> [Int]
pseudoRandom seed n = take n (iterate (\x -> (x * 1103515245 + 12345) `mod` 2147483648) (seed + 1))
