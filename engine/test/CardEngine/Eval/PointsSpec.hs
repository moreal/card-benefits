-- | Phase 14 extension C: points programmes as currencies, point rewards
-- (rate, fixed, per unit with per-transaction or period-total accrual),
-- point-denominated caps and pools, valuation into net value.
module CardEngine.Eval.PointsSpec (spec) where

import CardEngine.Analyze.Breakpoints (Breakpoints (..), programBreakpoints)
import CardEngine.Compile
import CardEngine.Compile.Error
import CardEngine.Core.Program
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Explain (ExplanationLine (..), explainEvaluation, renderMoney)
import CardEngine.Surface.Json (UnresolvedReason (..))
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus (..))
import Data.Aeson (object, (.=))
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import EvalTestUtil
import Test.Hspec

mysh :: PointsId
mysh = PointsId "mysh"

pointsHeader :: [String]
pointsHeader =
  simpleCardHeader
    <> [ "  points:"
       , "    - {id: mysh, display_name: 마이신한포인트, value_per_point: {KRW: 1}}"
       , "    - {id: miles, display_name: KAL miles, value_per_point: {unresolved: {reason: \"the source does not value a mile\"}}}"
       ]

spec :: Spec
spec = describe "CardEngine.Eval points" $ do
  tieredRateSpec
  describe "currency behaviour" $ do
    it "parses and renders POINTS:<id> and never mixes it with won" $ do
      parseCurrency "POINTS:mysh" `shouldBe` Right (Points mysh)
      currencyCode (Points mysh) `shouldBe` "POINTS:mysh"
      addMoney (points mysh 10) (krw 10) `shouldBe` Left (CurrencyMismatch (Points mysh) KRW)
      renderMoney (points mysh 12300) `shouldBe` "mysh 12,300"

  describe "compilation" $ do
    it "requires point values to be resolved or assumed" $ do
      let r = compileYaml defaultCompileOptions (encodeUtf8 (T.pack (unlines (pointsHeader <> ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.005}}}"]))))
      fmap (const ()) r `shouldBe` Left [mkError (SpecPath ["card", "points", "miles", "value_per_point"]) (UnresolvedSourceValue (unresolvedReason "the source does not value a mile"))]
      let Right p = compileYaml (CompileOptions [Assumption (SpecPath ["card", "points", "miles", "value_per_point"]) (object ["KRW" .= (15 :: Int)]) (Just "user's valuation of a mile")]) (encodeUtf8 (T.pack (unlines (pointsHeader <> ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.005}}}"]))))
      cpStatus p `shouldBe` AssumptionBased
      fmap pdValuePerPoint (Map.lookup (PointsId "miles") (cpPoints p)) `shouldBe` Just (krw 15)
    it "rejects unknown programmes and caps in the wrong currency" $ do
      let base = simpleCardHeader <> ["  points: [{id: mysh, value_per_point: {KRW: 1}}]"]
          errsOf ls = either (map ceKind) (const []) (compileYaml defaultCompileOptions (encodeUtf8 (T.pack (unlines (base <> ls)))))
      errsOf ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: ghost, rate: 0.01}}}"] `shouldBe` [UnknownPointsReference (PointsId "ghost")]
      errsOf ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.01}}, limits: {per_transaction_reward: {KRW: 500}}}"] `shouldBe` [CurrencyMismatchError (Points mysh) KRW]
      errsOf ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.01}, limits: {per_period_reward: {period: calendar_month, max: {\"POINTS:mysh\": 500}}}}"] `shouldBe` [CurrencyMismatchError KRW (Points mysh)]
    it "rejects a money pool consumed by a points rule" $ do
      let ls = simpleCardHeader <> ["  points: [{id: mysh, value_per_point: {KRW: 1}}]", "benefit_pools:", "  - {id: p, period: calendar_month, capacity: {fixed: {KRW: 10000}}}", "benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.01}}, consumes_pool: p}"]
      either (map ceKind) (const []) (compileYaml defaultCompileOptions (encodeUtf8 (T.pack (unlines ls)))) `shouldBe` [PoolCurrencyMismatch (PoolId "p") KRW (Points mysh)]

  describe "evaluation" $ do
    let mkP extra = programWith [Assumption (SpecPath ["card", "points", "miles", "value_per_point"]) (object ["KRW" .= (15 :: Int)]) Nothing] (pointsHeader <> extra)
    it "earns points at a rate, values them into gross rewards, and keeps them separate from won" $ do
      let p = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.005}}}"]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 100000)])
      evPointsEarned e `shouldBe` Map.singleton mysh 500
      evPointsValue e `shouldBe` krw 500
      evGrossRewards e `shouldBe` krw 500
      evDiscounts e `shouldBe` krw 0
      rewardedAmounts e `shouldBe` [(TransactionId "t", RuleId "r", points mysh 500)]
      map elTextOf (explainEvaluation p e) `shouldSatisfy` any (== "- 마이신한포인트: 500 points, valued at ₩500 (₩1 per point)")
    it "values miles at the assumed rate and reports the assumption" $ do
      let p = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_per_unit: {points: miles, unit: {KRW: 1000}, points_per_unit: 1}}}"]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "t" "2025-03-01T10:00:00+09:00" 123456)])
      evPointsEarned e `shouldBe` Map.singleton (PointsId "miles") 123 -- floor(123,456 / 1,000)
      evGrossRewards e `shouldBe` krw (123 * 15)
      length (emAssumptions (evMeta e)) `shouldBe` 1
    it "accrues per-unit points on the period total when declared (Air One)" $ do
      let perTx = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_per_unit: {points: miles, unit: {KRW: 1000}, points_per_unit: 1, accrual: per_transaction, rounding: round_half_up}}}"]
          total = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_per_unit: {points: miles, unit: {KRW: 1000}, points_per_unit: 1, accrual: period_total, rounding: round_half_up}}}"]
          ledger = ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 1400), PurchasePosted (purchaseAt "b" "2025-03-02T10:00:00+09:00" 1400)]
      evPointsEarned (evalOkWith (mkEnv (2025, 3) (2025, 3)) perTx ledger) `shouldBe` Map.singleton (PointsId "miles") 2 -- round(1.4) + round(1.4)
      let e = evalOkWith (mkEnv (2025, 3) (2025, 3)) total ledger
      evPointsEarned e `shouldBe` Map.singleton (PointsId "miles") 3 -- round(2.8)
      map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` [points (PointsId "miles") 1, points (PointsId "miles") 2]
    it "grants fixed points per unit with a per-transaction cap (Point Plan utilities)" $ do
      let p = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_per_unit: {points: mysh, unit: {KRW: 20000}, points_per_unit: 1000}}, limits: {per_transaction_reward: {\"POINTS:mysh\": 5000}}}"]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 63000), PurchasePosted (purchaseAt "b" "2025-03-02T10:00:00+09:00" 250000)])
      map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` [points mysh 3000, points mysh 5000]
    it "applies point-denominated period caps and pools" $ do
      let p =
            mkP
              [ "benefit_pools:"
              , "  - {id: pts, period: calendar_month, capacity: {fixed: {\"POINTS:mysh\": 700}}}"
              , "benefits:"
              , "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.01}}, limits: {per_period_reward: {period: calendar_month, max: {\"POINTS:mysh\": 600}}}, consumes_pool: pts}"
              ]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 50000), PurchasePosted (purchaseAt "b" "2025-03-02T10:00:00+09:00" 50000)])
      map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` [points mysh 500, points mysh 100]
      map psPools (evPeriods e) `shouldBe` [[PoolUsage (PoolId "pts") (points mysh 600) (points mysh 700)]]
    it "does not cap points at the billed amount" $ do
      let p = mkP ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {fixed_points: {points: mysh, amount: 1000}}}"]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 300)])
      evPointsEarned e `shouldBe` Map.singleton mysh 1000
    it "claws back points on cancellation" $ do
      let p = mkP ["  reversal_policy: {same_period: clawback_in_reversal_period}", "benefits:", "  - {id: r, when: {merchant: shop}, reward: {points_rate: {points: mysh, rate: 0.01}}}"]
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 50000), reversalOf "rev" "a" "2025-03-05T10:00:00+09:00"])
      evPointsEarned e `shouldBe` Map.singleton mysh 0
      evGrossRewards e `shouldBe` krw 0
      [amt | Clawback _ _ _ _ amt <- evTrace e] `shouldBe` [points mysh (-500)]
  where
    elTextOf = elText
    unresolvedReason r = UnresolvedReason r []

-- Phase 14 extension D: rates that depend on the transaction amount bracket
-- (Point Plan: 건당 결제금액별 0.5~3%).
tieredRateSpec :: Spec
tieredRateSpec = describe "amount-tiered rates" $ do
  let tiers =
        [ "        - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 30000}, rate: 0.005}"
        , "        - {min_inclusive: {KRW: 30000}, max_exclusive: {KRW: 100000}, rate: 0.007}"
        , "        - {min_inclusive: {KRW: 100000}, max_exclusive: {KRW: 300000}, rate: 0.01}"
        , "        - {min_inclusive: {KRW: 300000}, max_exclusive: {KRW: 1000000}, rate: 0.02}"
        , "        - {min_inclusive: {KRW: 1000000}, rate: 0.03}"
        ]
      card = simpleCardHeader <> ["  points: [{id: mysh, value_per_point: {KRW: 1}}]", "benefits:", "  - id: daily", "    when: {geography: domestic}", "    reward:", "      points_rate_by_amount:", "        points: mysh", "        tiers:"] <> tiers
      p = programFromYaml card
  it "applies the bracket's rate to the whole amount" $ do
    let e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt ("t" <> show i) ("2025-03-0" <> show i <> "T10:00:00+09:00") amt) | (i, amt) <- zip [1 :: Int ..] [29999, 30000, 99999, 100000, 300000, 1000000]])
    map (\(_, _, m) -> moneyMinorUnits m) (rewardedAmounts e) `shouldBe` [149, 210, 699, 1000, 6000, 30000]
  it "also works for percentage discounts and exposes bracket edges as breakpoints" $ do
    let d = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward:", "      percentage_off_by_amount:", "        - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 50000}, rate: 0.01}", "        - {min_inclusive: {KRW: 50000}, rate: 0.05}"])
        e = evalOkWith (mkEnv (2025, 3) (2025, 3)) d (ledgerOf [PurchasePosted (purchaseAt "a" "2025-03-01T10:00:00+09:00" 49999), PurchasePosted (purchaseAt "b" "2025-03-02T10:00:00+09:00" 50000)])
    map (\(_, _, m) -> m) (rewardedAmounts e) `shouldBe` [krw 499, krw 2500]
    bkTransaction (programBreakpoints d) `shouldSatisfy` elem (krw 50000)
  it "validates bracket structure and rates" $ do
    let bad ts = compileYaml defaultCompileOptions (encodeUtf8 (T.pack (unlines (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward:", "      percentage_off_by_amount:"] <> ts))))
    either (map ceKind) (const []) (bad ["        - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 100}, rate: 0.01}", "        - {min_inclusive: {KRW: 200}, rate: 0.02}"]) `shouldBe` [InvalidTiers TiersGap]
    either (map ceKind) (const []) (bad ["        - {min_inclusive: {KRW: 0}, rate: 1.5}"]) `shouldBe` [InvalidPercentage (Rate (3 / 2))]
