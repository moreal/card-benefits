-- | Decision 0024: metric-tiered reward rates (전월실적 구간별 적립률) and
-- per-period eligible transaction-amount caps (결제금액 기준 한도).
module CardEngine.Eval.TieredRateSpec (spec) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Time
import Data.Map.Strict qualified as Map
import EvalTestUtil
import Test.Hspec

-- | A points card whose rate is decided by the previous month's spend.
ratedCard :: [String]
ratedCard =
  [ "dsl_version: 1"
  , "card:"
  , "  id: t"
  , "  display_name: T"
  , "  date_basis: occurred_date"
  , "  points:"
  , "    - id: p"
  , "      value_per_point: {KRW: 1}"
  , "spend_metrics:"
  , "  - id: prev"
  , "    window: previous_calendar_month"
  , "    domestic_date_basis: occurred_date"
  , "    overseas_date_basis: occurred_date"
  , "benefits:"
  , "  - id: shop"
  , "    when: {merchant: shop}"
  , "    reward:"
  , "      points_rate_by_metric:"
  , "        points: p"
  , "        metric: prev"
  , "        tiers:"
  , "          - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 500000}, rate: 0.01}"
  , "          - {min_inclusive: {KRW: 500000}, max_exclusive: {KRW: 1000000}, rate: 0.02}"
  , "          - {min_inclusive: {KRW: 1000000}, rate: 0.05}"
  ]

-- | A discount whose rate tiers only start at 300k of previous-month spend.
gatedRateCard :: [String]
gatedRateCard =
  simpleCardHeader
    <> [ "spend_metrics:"
       , "  - id: prev"
       , "    window: previous_calendar_month"
       , "    domestic_date_basis: occurred_date"
       , "    overseas_date_basis: occurred_date"
       , "benefits:"
       , "  - id: shop"
       , "    when: {merchant: shop}"
       , "    reward:"
       , "      percentage_off_by_metric:"
       , "        metric: prev"
       , "        tiers:"
       , "          - {min_inclusive: {KRW: 300000}, rate: 0.10}"
       ]

-- | 통신-style: a special rate on the first 100k of monthly spend, then the
-- general rule takes over (exclusive stacking falls through on zero).
spendCapCard :: [String]
spendCapCard =
  [ "dsl_version: 1"
  , "card:"
  , "  id: t"
  , "  display_name: T"
  , "  date_basis: occurred_date"
  , "  benefit_stacking: exclusive_first_rewarded"
  , "benefits:"
  , "  - id: special"
  , "    when: {category: telecom}"
  , "    reward: {percentage_off: 0.05}"
  , "    limits:"
  , "      per_period_transaction_amount: {period: calendar_month, max: {KRW: 100000}}"
  , "  - id: general"
  , "    when: {category: telecom}"
  , "    reward: {percentage_off: 0.01}"
  ]

-- | 주유-style: points per unit with a monthly eligible-amount cap.
ppuSpendCapCard :: [String]
ppuSpendCapCard =
  [ "dsl_version: 1"
  , "card:"
  , "  id: t"
  , "  display_name: T"
  , "  date_basis: occurred_date"
  , "  points:"
  , "    - id: p"
  , "      value_per_point: {KRW: 1}"
  , "benefits:"
  , "  - id: fuel"
  , "    when: {category: fuel}"
  , "    reward:"
  , "      points_per_unit:"
  , "        points: p"
  , "        unit: {KRW: 2000}"
  , "        points_per_unit: 60"
  , "        accrual: per_transaction"
  , "    limits:"
  , "      per_period_transaction_amount: {period: calendar_month, max: {KRW: 200000}}"
  ]

dailySpendCapCard :: [String]
dailySpendCapCard =
  simpleCardHeader
    <> [ "benefits:"
       , "  - id: shop"
       , "    when: {merchant: shop}"
       , "    reward: {percentage_off: 0.05}"
       , "    limits:"
       , "      per_period_transaction_amount: {period: calendar_day, max: {KRW: 50000}}"
       ]

prevOf :: [(Int, Integer)] -> EvalEnvironment
prevOf months =
  (mkEnv (2025, 3) (2025, 4)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.fromList [(MonthKey 2025 m, krw n) | (m, n) <- months])}

spec :: Spec
spec = describe "CardEngine.Eval decision 0024" $ do
  describe "metric-tiered rates" $ do
    it "picks the rate from the month's metric tier" $ do
      let p = programFromYaml ratedCard
          e =
            evalOkWith
              (prevOf [(2, 400000), (3, 1200000)])
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "march" "2025-03-10T10:00:00+09:00" "shop" 100000)
                  , PurchasePosted (purchase "april" "2025-04-10T10:00:00+09:00" "shop" 100000)
                  ]
              )
      -- 1% of 100k in March (metric 400k), 5% in April (metric 1.2m)
      rewardedAmounts e `shouldBe` [(TransactionId "march", RuleId "shop", Money (Points (PointsId "p")) 1000), (TransactionId "april", RuleId "shop", Money (Points (PointsId "p")) 5000)]
      evPointsEarned e `shouldBe` Map.singleton (PointsId "p") 6000
    it "grants nothing below the first tier" $ do
      let p = programFromYaml gatedRateCard
          e = evalOkWith (prevOf [(2, 100000)]) p (ledgerOf [PurchasePosted (purchase "t1" "2025-03-10T10:00:00+09:00" "shop" 50000)])
      rewardedAmounts e `shouldBe` []
      case outcomeFor "t1" "shop" e of
        Just (ZeroReward RawRewardZero _) -> pure ()
        other -> expectationFailure ("expected raw-zero outcome, got " <> show other)
    it "applies the tier rate at and above its lower bound" $ do
      let p = programFromYaml gatedRateCard
          e = evalOkWith (prevOf [(2, 300000)]) p (ledgerOf [PurchasePosted (purchase "t1" "2025-03-10T10:00:00+09:00" "shop" 50000)])
      rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "shop", krw 5000)]
  describe "per_period_transaction_amount" $ do
    it "rewards the crossing transaction on the remaining eligible amount and falls through once exhausted" $ do
      let p = programFromYaml spendCapCard
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchaseWith (setCategory "telecom") "t1" "2025-03-01T10:00:00+09:00" "kt" 70000)
                  , PurchasePosted (purchaseWith (setCategory "telecom") "t2" "2025-03-02T10:00:00+09:00" "kt" 60000)
                  , PurchasePosted (purchaseWith (setCategory "telecom") "t3" "2025-03-03T10:00:00+09:00" "kt" 50000)
                  ]
              )
      rewardedAmounts e
        `shouldBe` [ (TransactionId "t1", RuleId "special", krw 3500) -- 5% of 70k
                   , (TransactionId "t2", RuleId "special", krw 1500) -- 5% of the remaining 30k
                   , (TransactionId "t3", RuleId "general", krw 500) -- special exhausted, 1% fallback
                   ]
      case outcomeFor "t3" "special" e of
        Just (ZeroReward SpendCapExhausted _) -> pure ()
        other -> expectationFailure ("expected spend-cap-exhausted outcome, got " <> show other)
      -- the crossing transaction documents its clamp
      case outcomeFor "t2" "special" e of
        Just (Rewarded d) -> do
          rdSpendCapRemainingBefore d `shouldBe` Just (krw 30000)
          rdEligibleBase d `shouldBe` Just (krw 30000)
        other -> expectationFailure ("expected rewarded outcome, got " <> show other)
      -- exclusive stacking still blocks the general rule on rewarded ones
      outcomeFor "t2" "general" e `shouldBe` Just (ExcludedByStacking (RuleId "special"))
    it "clamps a points-per-unit base to the remaining eligible amount" $ do
      let p = programFromYaml ppuSpendCapCard
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchaseWith (setCategory "fuel") "f1" "2025-03-01T10:00:00+09:00" "soil" 150000)
                  , PurchasePosted (purchaseWith (setCategory "fuel") "f2" "2025-03-02T10:00:00+09:00" "soil" 100000)
                  , PurchasePosted (purchaseWith (setCategory "fuel") "f3" "2025-03-03T10:00:00+09:00" "soil" 50000)
                  ]
              )
      -- 150k/2000 = 75 units -> 4500P; then 50k eligible -> 25 units -> 1500P
      rewardedAmounts e
        `shouldBe` [ (TransactionId "f1", RuleId "fuel", Money (Points (PointsId "p")) 4500)
                   , (TransactionId "f2", RuleId "fuel", Money (Points (PointsId "p")) 1500)
                   ]
      case outcomeFor "f3" "fuel" e of
        Just (ZeroReward SpendCapExhausted _) -> pure ()
        other -> expectationFailure ("expected spend-cap-exhausted outcome, got " <> show other)
    it "follows a metric-tiered maximum, including zero below the first tier (decision 0026)" $ do
      let card =
            simpleCardHeader
              <> [ "spend_metrics:"
                 , "  - id: prev"
                 , "    window: previous_calendar_month"
                 , "    domestic_date_basis: occurred_date"
                 , "    overseas_date_basis: occurred_date"
                 , "benefits:"
                 , "  - id: fuel"
                 , "    when: {category: fuel}"
                 , "    reward: {percentage_off: 0.035}"
                 , "    limits:"
                 , "      per_period_transaction_amount:"
                 , "        period: calendar_month"
                 , "        max:"
                 , "          tiered:"
                 , "            metric: prev"
                 , "            tiers:"
                 , "              - {min_inclusive: {KRW: 300000}, max_exclusive: {KRW: 600000}, value: {KRW: 200000}}"
                 , "              - {min_inclusive: {KRW: 600000}, value: {KRW: 400000}}"
                 ]
          p = programFromYaml card
          buy n ident = PurchasePosted (purchaseWith (setCategory "fuel") ident ("2025-03-0" <> show n <> "T10:00:00+09:00") "s-oil" 250000)
          ledger = ledgerOf [buy (1 :: Int) "f1", buy 2 "f2"]
      -- tier 1 (metric 400k): 200k eligible -> 7,000 then exhausted
      rewardedAmounts (evalOkWith (prevOf [(2, 400000)]) p ledger)
        `shouldBe` [(TransactionId "f1", RuleId "fuel", krw 7000)]
      -- tier 2 (metric 700k): 400k eligible -> 8,750 + 5,250 (250k then 150k)
      rewardedAmounts (evalOkWith (prevOf [(2, 700000)]) p ledger)
        `shouldBe` [(TransactionId "f1", RuleId "fuel", krw 8750), (TransactionId "f2", RuleId "fuel", krw 5250)]
      -- below the first tier: zero eligible amount from the start
      let e = evalOkWith (prevOf [(2, 200000)]) p ledger
      rewardedAmounts e `shouldBe` []
      case outcomeFor "f1" "fuel" e of
        Just (ZeroReward SpendCapExhausted _) -> pure ()
        other -> expectationFailure ("expected spend-cap-exhausted outcome, got " <> show other)
    it "clamps with the binding cap when monthly and daily caps combine (decision 0026)" $ do
      let card =
            simpleCardHeader
              <> [ "benefits:"
                 , "  - id: fuel"
                 , "    when: {category: fuel}"
                 , "    reward: {percentage_off: 0.10}"
                 , "    limits:"
                 , "      per_period_transaction_amount:"
                 , "        - {period: calendar_day, max: {KRW: 100000}}"
                 , "        - {period: calendar_month, max: {KRW: 150000}}"
                 ]
          p = programFromYaml card
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchaseWith (setCategory "fuel") "d1" "2025-03-01T09:00:00+09:00" "s-oil" 120000)
                  , PurchasePosted (purchaseWith (setCategory "fuel") "d2" "2025-03-01T18:00:00+09:00" "s-oil" 50000)
                  , PurchasePosted (purchaseWith (setCategory "fuel") "d3" "2025-03-02T09:00:00+09:00" "s-oil" 80000)
                  ]
              )
      -- d1: daily cap binds (100k of 120k -> 10,000); d2: same day, exhausted;
      -- d3: next day the daily cap resets but only 50k remains of the month
      rewardedAmounts e
        `shouldBe` [ (TransactionId "d1", RuleId "fuel", krw 10000)
                   , (TransactionId "d3", RuleId "fuel", krw 5000)
                   ]
      case outcomeFor "d2" "fuel" e of
        Just (ZeroReward SpendCapExhausted _) -> pure ()
        other -> expectationFailure ("expected spend-cap-exhausted outcome, got " <> show other)
    it "resets a calendar_day cap at the local day boundary" $ do
      let p = programFromYaml dailySpendCapCard
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "d1a" "2025-03-01T10:00:00+09:00" "shop" 30000)
                  , PurchasePosted (purchase "d1b" "2025-03-01T12:00:00+09:00" "shop" 40000)
                  , PurchasePosted (purchase "d2" "2025-03-02T10:00:00+09:00" "shop" 40000)
                  ]
              )
      rewardedAmounts e
        `shouldBe` [ (TransactionId "d1a", RuleId "shop", krw 1500) -- 5% of 30k
                   , (TransactionId "d1b", RuleId "shop", krw 1000) -- 5% of the remaining 20k
                   , (TransactionId "d2", RuleId "shop", krw 2000) -- fresh day
                   ]
