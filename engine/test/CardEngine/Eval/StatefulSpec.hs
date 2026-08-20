-- | Phase 5: stateful rules — count limits with chronological selection,
-- shared pools, spend metrics, tiered capacity, gates, stacking, period
-- transitions, reversal policies, and explicit refusal of unsupported
-- constructs.
module CardEngine.Eval.StatefulSpec (spec) where

import CardEngine.Compile
import CardEngine.Compile.Error (CompileError (..), CompileErrorKind (..), SpecPath (..))
import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Surface.Types (SelectionPolicy (..))
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Time
import CardEngine.Types.Transaction (PaymentChannel (..), TransactionGeography (..))
import Data.Aeson (Value (..))
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import EvalTestUtil
import Test.Hspec

-- | Two rules sharing a tiered pool, plus a metric-gated rule.
pooledCard :: [String]
pooledCard =
  simpleCardHeader
    <> [ "spend_metrics:"
       , "  - id: prev"
       , "    window: previous_calendar_month"
       , "    domestic_date_basis: occurred_date"
       , "    overseas_date_basis: posted_date"
       , "    exclude: {category: taxes}"
       , "    refund_policy: remove_from_original_period"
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
       , "      eligible_transactions: {period: calendar_month, max_count: 2, selection: chronological}"
       , "    consumes_pool: pool"
       , "  - id: b"
       , "    when: {merchant: b-shop}"
       , "    reward: {fixed_discount: {KRW: 3000}}"
       , "    consumes_pool: pool"
       , "  - id: gated"
       , "    when: {merchant: g-shop}"
       , "    reward: {percentage_off: 0.01}"
       , "    requires: {metric_at_least: {metric: prev, amount: {KRW: 300000}}}"
       ]

-- | Same card, but with a later-period reversal policy so cross-month
-- reversals reach the metric logic.
withLaterReversal :: [String] -> [String]
withLaterReversal = map (\l -> if l == "  date_basis: occurred_date" then "  date_basis: occurred_date\n  reversal_policy: {later_period: restore_original_period}" else l)

prevSpend :: Integer -> EvalEnvironment
prevSpend n = (mkEnv (2025, 3) (2025, 3)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.singleton (MonthKey 2025 2) (krw n))}

spec :: Spec
spec = describe "CardEngine.Eval stateful semantics" $ do
  dailySpec
  tieredCountSpec
  describe "count limits (chronological)" $ do
    it "rewards the first N eligible transactions by date, breaking ties by id" $ do
      let p = programFromYaml pooledCard
          e =
            evalOkWith
              (prevSpend 700000)
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "z-later-id" "2025-03-01T10:00:00+09:00" "a-shop" 10000)
                  , PurchasePosted (purchase "a-earlier-id" "2025-03-01T10:00:00+09:00" "a-shop" 20000)
                  , PurchasePosted (purchase "third" "2025-03-02T10:00:00+09:00" "a-shop" 30000)
                  ]
              )
      rewardedAmounts e `shouldBe` [(TransactionId "a-earlier-id", RuleId "a", krw 2000), (TransactionId "z-later-id", RuleId "a", krw 1000)]
      outcomeFor "third" "a" e `shouldBe` Just (CountExhausted (SelectionTrace Chronological 3 2 CalendarMonth))
    it "resets counts at the period boundary" $ do
      let p = programFromYaml pooledCard
          env = (mkEnv (2025, 3) (2025, 4)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.fromList [(MonthKey 2025 2, krw 700000), (MonthKey 2025 3, krw 700000)])}
          e =
            evalOkWith
              env
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "m1" "2025-03-01T10:00:00+09:00" "a-shop" 10000)
                  , PurchasePosted (purchase "m2" "2025-03-02T10:00:00+09:00" "a-shop" 10000)
                  , PurchasePosted (purchase "m3" "2025-03-03T10:00:00+09:00" "a-shop" 10000)
                  , PurchasePosted (purchase "a1" "2025-04-01T10:00:00+09:00" "a-shop" 10000)
                  ]
              )
      map (\(t, _, _) -> t) (rewardedAmounts e) `shouldBe` map TransactionId ["m1", "m2", "a1"]
    it "does not consume a count slot when the pool leaves nothing to grant" $ do
      let p = programFromYaml pooledCard
          e =
            evalOkWith
              (prevSpend 700000)
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "big-b" "2025-03-01T10:00:00+09:00" "b-shop" 100000) -- 3000
                  , PurchasePosted (purchase "a1" "2025-03-02T10:00:00+09:00" "a-shop" 200000) -- 5000
                  , PurchasePosted (purchase "a2" "2025-03-03T10:00:00+09:00" "a-shop" 200000) -- 5000
                  , PurchasePosted (purchase "b2" "2025-03-04T10:00:00+09:00" "b-shop" 100000) -- 3000
                  , PurchasePosted (purchase "b3" "2025-03-05T10:00:00+09:00" "b-shop" 100000) -- 3000
                  , PurchasePosted (purchase "b4" "2025-03-06T10:00:00+09:00" "b-shop" 100000) -- 1000 (pool)
                  , PurchasePosted (purchase "a3" "2025-03-07T10:00:00+09:00" "a-shop" 200000) -- count exhausted (2 used)
                  ]
              )
      map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` map krw [3000, 5000, 5000, 3000, 3000, 1000]
      outcomeFor "a3" "a" e `shouldBe` Just (CountExhausted (SelectionTrace Chronological 3 2 CalendarMonth))
      map psPools (evPeriods e) `shouldBe` [[PoolUsage (PoolId "pool") (krw 20000) (krw 20000)]]

  describe "spend metrics" $ do
    it "computes previous-month spend from the ledger with exclusions" $ do
      let p = programFromYaml pooledCard
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "feb1" "2025-02-10T10:00:00+09:00" "grocery" 250000)
                  , PurchasePosted (purchase "feb2" "2025-02-11T10:00:00+09:00" "grocery" 100000)
                  , PurchasePosted (purchaseWith (setCategory "taxes") "tax" "2025-02-12T10:00:00+09:00" "gov" 500000)
                  , PurchasePosted (purchase "mar" "2025-03-01T10:00:00+09:00" "b-shop" 10000)
                  ]
              )
      [mtValue mt | PeriodOpened _ mts _ <- evTrace e, mt <- mts] `shouldBe` [krw 350000]
      map psPools (evPeriods e) `shouldBe` [[PoolUsage (PoolId "pool") (krw 3000) (krw 10000)]]
    it "uses the posted date for overseas transactions in the metric" $ do
      let p = programFromYaml pooledCard
          -- occurred in January, posted (매입) in February: counts for March's previous-month spend
          overseas = setPosted "2025-02-02T10:00:00+09:00" (setGeography Overseas (purchase "ovs" "2025-01-31T10:00:00+09:00" "airbnb" 650000))
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted overseas, PurchasePosted (purchase "mar" "2025-03-01T10:00:00+09:00" "b-shop" 10000)])
      [mtValue mt | PeriodOpened _ mts _ <- evTrace e, mt <- mts] `shouldBe` [krw 650000]
    it "fails explicitly when an overseas transaction lacks the posted date" $ do
      let p = programFromYaml pooledCard
          overseas = setGeography Overseas (purchase "ovs" "2025-02-05T10:00:00+09:00" "airbnb" 650000)
      evaluate (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted overseas]) `shouldBe` Left (MissingTransactionDate (TransactionId "ovs") PostedDate)
    it "lets an environment override win over the ledger, visibly" $ do
      let p = programFromYaml pooledCard
          e = evalOkWith (prevSpend 650000) p (ledgerOf [PurchasePosted (purchase "feb" "2025-02-10T10:00:00+09:00" "grocery" 100000), PurchasePosted (purchase "mar" "2025-03-01T10:00:00+09:00" "b-shop" 10000)])
      [(mtValue mt, mtSource mt, mtLedgerValue mt) | PeriodOpened _ mts _ <- evTrace e, mt <- mts] `shouldBe` [(krw 650000, FromEnvironment, krw 100000)]
    it "gates rules on the metric and explains the failure" $ do
      let p = programFromYaml pooledCard
          low = evalOkWith (prevSpend 200000) p (ledgerOf [PurchasePosted (purchase "g" "2025-03-01T10:00:00+09:00" "g-shop" 100000)])
          high = evalOkWith (prevSpend 300000) p (ledgerOf [PurchasePosted (purchase "g" "2025-03-01T10:00:00+09:00" "g-shop" 100000)])
      outcomeFor "g" "gated" low `shouldBe` Just (GateNotMet (MetricId "prev") (krw 200000) (krw 300000))
      rewardedAmounts high `shouldBe` [(TransactionId "g", RuleId "gated", krw 1000)]
    it "removes reversed purchases from the metric under remove_from_original_period" $ do
      let p = programFromYaml (withLaterReversal pooledCard)
          e =
            evalOkWith
              (mkEnv (2025, 3) (2025, 3))
              p
              ( ledgerOf
                  [ PurchasePosted (purchase "feb" "2025-02-10T10:00:00+09:00" "grocery" 700000)
                  , reversalOf "r" "feb" "2025-03-02T10:00:00+09:00"
                  , PurchasePosted (purchase "mar" "2025-03-01T10:00:00+09:00" "b-shop" 10000)
                  ]
              )
      [mtValue mt | PeriodOpened _ mts _ <- evTrace e, mt <- mts] `shouldBe` [krw 0]
    it "refuses cross-month reversals when the metric refund policy is unspecified" $ do
      let noPolicy = filter (/= "    refund_policy: remove_from_original_period") pooledCard
          p = programFromYaml (withLaterReversal noPolicy)
      evaluate (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchase "feb" "2025-02-10T10:00:00+09:00" "grocery" 700000), reversalOf "r" "feb" "2025-03-02T10:00:00+09:00"])
        `shouldBe` Left (UnsupportedReversal (ReversalId "r") (TransactionId "feb") (MetricRefundPolicyUnspecified (MetricId "prev")))

  describe "tiered pool capacity" $
    it "changes capacity month by month as the previous-month spend changes" $ do
      let p = programFromYaml pooledCard
          env = (mkEnv (2025, 3) (2025, 5)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.fromList [(MonthKey 2025 2, krw 100000), (MonthKey 2025 3, krw 400000), (MonthKey 2025 4, krw 900000)])}
          e = evalOkWith env p (ledgerOf [PurchasePosted (purchase ("t" <> show m) ("2025-0" <> show m <> "-01T10:00:00+09:00") "b-shop" 10000) | m <- [3, 4, 5 :: Int]])
      map (map puCapacity . psPools) (evPeriods e) `shouldBe` [[krw 0], [krw 10000], [krw 20000]]
      map psGrossRewards (evPeriods e) `shouldBe` [krw 0, krw 3000, krw 3000]
      outcomeFor "t3" "b" e `shouldSatisfy` \case
        Just (ZeroReward PoolExhausted _) -> True
        _ -> False

  describe "stacking" $ do
    let two rules = simpleCardHeader <> ["  benefit_stacking: " <> rules, "benefits:", "  - {id: first, when: {merchant: shop}, reward: {percentage_off: 0.05}}", "  - {id: second, when: {merchant: shop}, reward: {percentage_off: 0.01}}"]
    it "exclusive_first_rewarded lets only the first rewarding rule pay" $ do
      let e = evalOk (programFromYaml (two "exclusive_first_rewarded")) (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000)])
      rewardedAmounts e `shouldBe` [(TransactionId "t", RuleId "first", krw 500)]
      outcomeFor "t" "second" e `shouldBe` Just (ExcludedByStacking (RuleId "first"))
    it "stackable lets both rules pay" $ do
      let e = evalOk (programFromYaml (two "stackable")) (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000)])
      map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` [krw 500, krw 100]
    -- KB YOU Wish up: KB Pay 할인은 통신/구독 할인과 중복 적용 불가 (docs/decisions/0018)
    it "exclusive_with blocks only the declared pair under stackable" $ do
      let card =
            simpleCardHeader
              <> [ "  benefit_stacking: stackable"
                 , "benefits:"
                 , "  - {id: area, when: {category: telecom}, reward: {percentage_off: 0.10}}"
                 , "  - {id: pay, when: {channel: kb_pay}, reward: {percentage_off: 0.05}, exclusive_with: [area]}"
                 , "  - {id: extra, when: {merchant: shop}, reward: {percentage_off: 0.01}}"
                 ]
          tx = purchaseWith (setChannel (OtherChannel "kb_pay") . setCategory "telecom") "t" "2025-03-01T10:00:00+09:00" "shop" 10000
          e = evalOk (programFromYaml card) (ledgerOf [PurchasePosted tx])
      rewardedAmounts e `shouldBe` [(TransactionId "t", RuleId "area", krw 1000), (TransactionId "t", RuleId "extra", krw 100)]
      outcomeFor "t" "pay" e `shouldBe` Just (ExcludedByStacking (RuleId "area"))
    it "exclusive_with is symmetric: the closure also blocks the rule that did not list it" $ do
      let card =
            simpleCardHeader
              <> [ "  benefit_stacking: stackable"
                 , "benefits:"
                 , "  - {id: pay, when: {channel: kb_pay}, reward: {percentage_off: 0.05}, exclusive_with: [area]}"
                 , "  - {id: area, when: {category: telecom}, reward: {percentage_off: 0.10}}"
                 ]
          tx = purchaseWith (setChannel (OtherChannel "kb_pay") . setCategory "telecom") "t" "2025-03-01T10:00:00+09:00" "shop" 10000
          e = evalOk (programFromYaml card) (ledgerOf [PurchasePosted tx])
      rewardedAmounts e `shouldBe` [(TransactionId "t", RuleId "pay", krw 500)]
      outcomeFor "t" "area" e `shouldBe` Just (ExcludedByStacking (RuleId "pay"))

  -- SOL트래블: 해외 수수료는 전월 국내 40만원 이상이면 면제 (docs/decisions/0019)
  describe "conditional fee waivers" $
    it "waives a rate fee when the period's metric meets the gate and charges it otherwise" $ do
      let p =
            programFromYaml
              ( simpleCardHeader
                  <> [ "spend_metrics:"
                     , "  - {id: prev, window: previous_calendar_month, date_basis: occurred_date}"
                     , "benefits:"
                     , "  - {id: r, when: {geography: overseas}, reward: {percentage_off: 0.01}}"
                     , "fees:"
                     , "  - {id: brand, kind: foreign_brand_fee, rate: 0.01, waived_when: {metric_at_least: {metric: prev, amount: {KRW: 400000}}}}"
                     ]
              )
          env = (mkEnv (2025, 3) (2025, 4)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.fromList [(MonthKey 2025 2, krw 500000), (MonthKey 2025 3, krw 100000)])}
          abroad ident when = purchaseWith (setGeography Overseas) ident when "abroad" 100000
          e = evalOkWith env p (ledgerOf [PurchasePosted (abroad "t1" "2025-03-05T10:00:00+09:00"), PurchasePosted (abroad "t2" "2025-04-05T10:00:00+09:00")])
      evForeignFees e `shouldBe` krw 1000
      [(t, f, m) | TransactionFeeWaived t f _ m _ _ _ <- evTrace e] `shouldBe` [(TransactionId "t1", FeeId "brand", krw 1000)]
      [(t, f, m) | TransactionFeeCharged t f _ m <- evTrace e] `shouldBe` [(TransactionId "t2", FeeId "brand", krw 1000)]

  describe "reversals" $ do
    it "refuses same-month reversals when the card does not specify a policy" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.05}}"])
      evaluate defaultEnvironment p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000), reversalOf "rev" "t" "2025-03-02T10:00:00+09:00"])
        `shouldBe` Left (UnsupportedReversal (ReversalId "rev") (TransactionId "t") SamePeriodPolicyUnspecified)
    it "records a clawback without a reward when the reversed purchase earned nothing" $ do
      let p = programFromYaml (["dsl_version: 1", "card: {id: c, display_name: C, date_basis: occurred_date, reversal_policy: {same_period: clawback_in_reversal_period}}", "benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.05}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchase "t" "2025-03-01T10:00:00+09:00" "other" 10000), reversalOf "rev" "t" "2025-03-02T10:00:00+09:00"])
      [t | ClawbackWithoutRecordedReward t _ _ <- evTrace e] `shouldBe` [TransactionId "t"]

  describe "month-end settlement (decision 0021)" $ do
    let rewardedTxs e = [(rtTransaction rt, rtRule rt, rdFinalReward d) | RuleEvaluated rt <- evTrace e, Rewarded d <- [rtOutcome rt]]
        outcomesOf e rid = [(rtTransaction rt, rtOutcome rt) | RuleEvaluated rt <- evTrace e, rtRule rt == rid]
    it "highest_transaction_amount picks the largest transactions at close" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {fixed_discount: {KRW: 500}}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: highest_transaction_amount}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "small" "2025-03-01T10:00:00+09:00" 10000), PurchasePosted (purchaseAt "big" "2025-03-20T10:00:00+09:00" 50000)])
      rewardedTxs e `shouldBe` [(TransactionId "big", RuleId "r", krw 500)]
      [o | (t, o) <- outcomesOf e (RuleId "r"), t == TransactionId "small", CountExhausted _ <- [o]] `shouldSatisfy` (not . null)
    it "highest_reward ranks by the computed benefit, not the amount" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {percentage_off_by_amount: [{min_inclusive: {KRW: 0}, max_exclusive: {KRW: 20000}, rate: 0.10}, {min_inclusive: {KRW: 20000}, rate: 0.03}]}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: highest_reward}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "big" "2025-03-01T10:00:00+09:00" 40000), PurchasePosted (purchaseAt "small" "2025-03-20T10:00:00+09:00" 15000)])
      rewardedTxs e `shouldBe` [(TransactionId "small", RuleId "r", krw 1500)]
    it "enforces daily buckets during the ranked walk" $ do
      let p =
            programFromYaml
              ( simpleCardHeader
                  <> [ "benefits:"
                     , "  - id: r"
                     , "    when: {merchant: shop}"
                     , "    reward: {fixed_discount: {KRW: 500}}"
                     , "    limits:"
                     , "      eligible_transactions:"
                     , "        - {period: calendar_day, max_count: 1, selection: chronological}"
                     , "        - {period: calendar_month, max_count: 2, selection: highest_transaction_amount}"
                     ]
              )
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "d1a" "2025-03-01T10:00:00+09:00" 50000), PurchasePosted (purchaseAt "d1b" "2025-03-01T15:00:00+09:00" 40000), PurchasePosted (purchaseAt "d2" "2025-03-02T10:00:00+09:00" 10000)])
      map (\(t, _, _) -> t) (rewardedTxs e) `shouldBe` [TransactionId "d1a", TransactionId "d2"]
    it "real-time grants win stacking conflicts against month-end settlement" $ do
      let p =
            programFromYaml
              ( simpleCardHeader
                  <> [ "  benefit_stacking: exclusive_first_rewarded"
                     , "benefits:"
                     , "  - id: monthend"
                     , "    when: {merchant: shop}"
                     , "    reward: {fixed_discount: {KRW: 300}}"
                     , "    limits: {eligible_transactions: {period: calendar_month, max_count: 5, selection: highest_transaction_amount}}"
                     , "  - id: instant"
                     , "    when: {merchant: shop}"
                     , "    reward: {percentage_off: 0.01}"
                     ]
              )
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000)])
      rewardedTxs e `shouldBe` [(TransactionId "t", RuleId "instant", krw 100)]
      outcomesOf e (RuleId "monthend") `shouldBe` [(TransactionId "t", ExcludedByStacking (RuleId "instant"))]
    it "deferred rules block each other in settlement order" $ do
      let p =
            programFromYaml
              ( simpleCardHeader
                  <> [ "  benefit_stacking: exclusive_first_rewarded"
                     , "benefits:"
                     , "  - id: m1"
                     , "    when: {merchant: shop}"
                     , "    reward: {fixed_discount: {KRW: 300}}"
                     , "    limits: {eligible_transactions: {period: calendar_month, max_count: 5, selection: highest_transaction_amount}}"
                     , "  - id: m2"
                     , "    when: {merchant: shop}"
                     , "    reward: {fixed_discount: {KRW: 200}}"
                     , "    limits: {eligible_transactions: {period: calendar_month, max_count: 5, selection: highest_transaction_amount}}"
                     ]
              )
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000)])
      rewardedTxs e `shouldBe` [(TransactionId "t", RuleId "m1", krw 300)]
      outcomesOf e (RuleId "m2") `shouldBe` [(TransactionId "t", ExcludedByStacking (RuleId "m1"))]
    it "allocates a by_rule_priority pool in priority order at close" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefit_pools:", "  - {id: p, period: calendar_month, capacity: {fixed: {KRW: 1000}}, allocation: {by_rule_priority: [b, a]}}", "benefits:", "  - {id: a, when: {merchant: x}, reward: {percentage_off: 0.05}, consumes_pool: p}", "  - {id: b, when: {merchant: yy}, reward: {percentage_off: 0.05}, consumes_pool: p}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchase "t1" "2025-03-01T10:00:00+09:00" "x" 12000), PurchasePosted (purchase "t2" "2025-03-02T10:00:00+09:00" "yy" 16000)])
      rewardedTxs e `shouldBe` [(TransactionId "t2", RuleId "b", krw 800), (TransactionId "t1", RuleId "a", krw 200)]
      evDiscounts e `shouldBe` krw 1000
    it "settles each month independently" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {fixed_discount: {KRW: 500}}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: highest_transaction_amount}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "m1a" "2025-03-01T10:00:00+09:00" 10000), PurchasePosted (purchaseAt "m1b" "2025-03-20T10:00:00+09:00" 30000), PurchasePosted (purchaseAt "m2a" "2025-04-05T10:00:00+09:00" 25000), PurchasePosted (purchaseAt "m2b" "2025-04-10T10:00:00+09:00" 5000)])
      map (\(t, _, _) -> t) (rewardedTxs e) `shouldBe` [TransactionId "m1b", TransactionId "m2a"]
    it "honors a calendar_day period cap independently per day (decision 0022)" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {percentage_off: 0.05}", "    limits: {per_period_reward: {period: calendar_day, max: {KRW: 1000}}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "d1a" "2025-03-01T10:00:00+09:00" 12000), PurchasePosted (purchaseAt "d1b" "2025-03-01T12:00:00+09:00" 12000), PurchasePosted (purchaseAt "d1c" "2025-03-01T14:00:00+09:00" 12000), PurchasePosted (purchaseAt "d2" "2025-03-02T10:00:00+09:00" 12000)])
      rewardedTxs e `shouldBe` [(TransactionId "d1a", RuleId "r", krw 600), (TransactionId "d1b", RuleId "r", krw 400), (TransactionId "d2", RuleId "r", krw 600)]
      [t | (t, o) <- outcomesOf e (RuleId "r"), ZeroReward PeriodCapExhausted _ <- [o]] `shouldBe` [TransactionId "d1c"]
    it "refuses clawbacks against a program with deferred rules" $ do
      let p = programFromYaml (["dsl_version: 1", "card: {id: c, display_name: C, date_basis: occurred_date, reversal_policy: {same_period: clawback_in_reversal_period}}", "benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {fixed_discount: {KRW: 500}}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: highest_transaction_amount}}"])
      evaluate defaultEnvironment p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000), reversalOf "rev" "t" "2025-03-02T10:00:00+09:00"])
        `shouldBe` Left (UnsupportedClawbackWithDeferredSettlement (RuleId "r") (ReversalId "rev"))
    it "accepts removal-mode reversals alongside deferred rules" $ do
      let p = programFromYaml (["dsl_version: 1", "card: {id: c, display_name: C, date_basis: occurred_date, reversal_policy: {same_period: restore_original_period}}", "benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {fixed_discount: {KRW: 500}}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: highest_transaction_amount}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000), PurchasePosted (purchaseAt "keep" "2025-03-05T10:00:00+09:00" 8000), reversalOf "rev" "t" "2025-03-02T10:00:00+09:00"])
      map (\(t, _, _) -> t) (rewardedTxs e) `shouldBe` [TransactionId "keep"]
      [t | TransactionRemovedByReversal t _ _ _ <- evTrace e] `shouldBe` [TransactionId "t"]

  describe "assumptions" $
    it "echoes applied assumptions in the trace and meta" $ do
      let selPath = SpecPath ["benefits", "r", "limits", "eligible_transactions", "selection"]
          p = programWith [Assumption selPath (String "chronological") (Just "assumed")] (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {percentage_off: 0.05}", "    limits: {eligible_transactions: {period: calendar_month, max_count: 1, selection: {unresolved: {reason: unknown}}}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 10000)])
      [aaPath a | AssumptionApplied a <- evTrace e] `shouldBe` [selPath]
      map aaPath (emAssumptions (evMeta e)) `shouldBe` [selPath]

-- Phase 14 extension A: daily count limits and several limits per rule
-- (Mr.Life: "일 1회 / 월 5회").
dailySpec :: Spec
dailySpec = describe "daily and combined count limits" $ do
  let card =
        simpleCardHeader
          <> [ "benefits:"
             , "  - id: cvs"
             , "    when: {category: convenience_store}"
             , "    reward: {percentage_off: 0.10}"
             , "    limits:"
             , "      per_transaction_reward: {KRW: 1000}"
             , "      eligible_transactions:"
             , "        - {period: calendar_day, max_count: 1, selection: chronological}"
             , "        - {period: calendar_month, max_count: 5, selection: chronological}"
             ]
      p = programFromYaml card
      cvs ident when amt = PurchasePosted (purchaseWith (setCategory "convenience_store") ident when "cu" amt)
  it "rewards at most one purchase per local day and five per month" $ do
    let e =
          evalOkWith
            (mkEnv (2025, 3) (2025, 3))
            p
            ( ledgerOf
                [ cvs "d1a" "2025-03-01T09:00:00+09:00" 5000
                , cvs "d1b" "2025-03-01T20:00:00+09:00" 5000 -- second of the day: denied
                , cvs "d2" "2025-03-02T09:00:00+09:00" 5000
                , cvs "d3" "2025-03-03T09:00:00+09:00" 5000
                , cvs "d4" "2025-03-04T09:00:00+09:00" 5000
                , cvs "d5" "2025-03-05T09:00:00+09:00" 5000
                , cvs "d6" "2025-03-06T09:00:00+09:00" 5000 -- sixth day: monthly limit
                ]
            )
    map (\(t, _, _) -> t) (rewardedAmounts e) `shouldBe` map TransactionId ["d1a", "d2", "d3", "d4", "d5"]
    outcomeFor "d1b" "cvs" e `shouldBe` Just (CountExhausted (SelectionTrace Chronological 2 1 CalendarDay))
    outcomeFor "d6" "cvs" e `shouldBe` Just (CountExhausted (SelectionTrace Chronological 6 5 CalendarMonth))
  it "uses the issuer's local day (KST) for the daily limit" $ do
    -- 14:00Z and 15:30Z on 03-01 are 23:00 and 00:30 KST: different days
    let e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [cvs "a" "2025-03-01T14:00:00Z" 5000, cvs "b" "2025-03-01T15:30:00Z" 5000])
    length (rewardedAmounts e) `shouldBe` 2
  it "reports both limits' positions on rewarded transactions" $ do
    let e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [cvs "a" "2025-03-01T09:00:00+09:00" 5000])
    case outcomeFor "a" "cvs" e of
      Just (Rewarded d) -> do
        map stPeriod (rdSelections d) `shouldBe` [CalendarDay, CalendarMonth]
        fmap stPeriod (rdSelection d) `shouldBe` Just CalendarMonth
      other -> expectationFailure (show other)
  it "rejects two limits over the same period at compile time" $ do
    let bad = simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {percentage_off: 0.1}", "    limits: {eligible_transactions: [{period: calendar_month, max_count: 1, selection: chronological}, {period: calendar_month, max_count: 2, selection: chronological}]}"]
    case compileYaml defaultCompileOptions (BS8.pack (unlines bad)) of
      Left errs -> map ceKind errs `shouldBe` [DuplicateCountLimitPeriod "CalendarMonth"]
      Right _ -> expectationFailure "compiled"

-- Phase 14 extension E: count limits that depend on a spend metric bracket
-- (Point Plan: 전월 40만원 미만 월 2회 / 이상 5회).
tieredCountSpec :: Spec
tieredCountSpec = describe "metric-tiered count limits" $ do
  let card =
        simpleCardHeader
          <> [ "spend_metrics:"
             , "  - {id: prev, window: previous_calendar_month, date_basis: occurred_date}"
             , "benefits:"
             , "  - id: dining"
             , "    when: {category: restaurant}"
             , "    reward: {fixed_discount: {KRW: 1000}}"
             , "    limits:"
             , "      eligible_transactions:"
             , "        period: calendar_month"
             , "        max_count:"
             , "          tiered:"
             , "            metric: prev"
             , "            tiers:"
             , "              - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 400000}, count: 2}"
             , "              - {min_inclusive: {KRW: 400000}, count: 5}"
             , "        selection: chronological"
             ]
      p = programFromYaml card
      dine :: Int -> LedgerEvent
      dine i = PurchasePosted (purchaseWith (setCategory "restaurant") ("d" <> show i) ("2025-03-" <> (if i < 10 then "0" else "") <> show i <> "T12:00:00+09:00") "bistro" 20000)
      env spend = (mkEnv (2025, 3) (2025, 3)){envMetricOverrides = Map.singleton (MetricId "prev") (Map.singleton (MonthKey 2025 2) (krw spend))}
  it "resolves the count from the period's metric value" $ do
    length (rewardedAmounts (evalOkWith (env 399999) p (ledgerOf (map dine [1 .. 7])))) `shouldBe` 2
    length (rewardedAmounts (evalOkWith (env 400000) p (ledgerOf (map dine [1 .. 7])))) `shouldBe` 5
    outcomeFor "d3" "dining" (evalOkWith (env 399999) p (ledgerOf (map dine [1 .. 7]))) `shouldBe` Just (CountExhausted (SelectionTrace Chronological 3 2 CalendarMonth))
  it "rejects unknown metrics and bad brackets" $ do
    let bad = simpleCardHeader <> ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.1}, limits: {eligible_transactions: {period: calendar_month, max_count: {tiered: {metric: ghost, tiers: [{min_inclusive: {KRW: 0}, count: 1}]}}, selection: chronological}}}"]
    case compileYaml defaultCompileOptions (BS8.pack (unlines bad)) of
      Left errs -> map ceKind errs `shouldBe` [UnknownSpendMetric (MetricId "ghost")]
      Right _ -> expectationFailure "compiled"
