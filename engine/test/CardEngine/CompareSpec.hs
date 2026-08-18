-- | Phase 8: comparison of net card value across the seed cards.
module CardEngine.CompareSpec (spec) where

import CardEngine.Compare
import CardEngine.Compile
import CardEngine.Eval.Environment
import CardEngine.Eval.Error (EvalError (..))
import CardEngine.Explain
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus (..))
import CardEngine.Types.Time
import Data.Aeson (Value, decode, encode)
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import EvalTestUtil
import Test.Hspec
import TestUtil

-- | The G8 basket: hospital ×2, Netflix, Coupang Wow, Coupang ×2 (₩174,890).
g8Ledger :: Ledger
g8Ledger =
  ledgerOf
    [ PurchasePosted (purchaseWith (setCategory "hospital") "hosp1" "2025-03-03T10:00:00+09:00" "seoul-clinic" 20000)
    , PurchasePosted (purchaseWith (setAttributes ["recurring"]) "nfx" "2025-03-05T10:00:00+09:00" "netflix" 7000)
    , PurchasePosted (purchase "wow" "2025-03-06T10:00:00+09:00" "coupang-wow" 7890)
    , PurchasePosted (purchase "mall1" "2025-03-08T10:00:00+09:00" "coupang" 60000)
    , PurchasePosted (purchaseWith (setCategory "hospital") "hosp2" "2025-03-10T10:00:00+09:00" "seoul-clinic" 20000)
    , PurchasePosted (purchase "mall2" "2025-03-15T10:00:00+09:00" "coupang" 60000)
    ]

envMarch :: FeeMode -> EvalEnvironment
envMarch mode =
  (mkEnv (2025, 3) (2025, 3))
    { envFeeMode = mode
    , envMetricOverrides = Map.singleton (MetricId "previous-month-eligible-spend") (Map.singleton (MonthKey 2025 2) (krw 800000))
    }

spec :: Spec
spec = describe "CardEngine.Compare" $ do
  happy <- runIO (loadSurfaceFixture "cards/shinhan-happy.yaml")
  simple <- runIO (loadSurfaceFixture "cards/shinhan-simple-plan.yaml")
  let Right happyP = compile defaultCompileOptions happy
      Right simpleP = compile defaultCompileOptions simple

  describe "seed cards on the G8 basket" $ do
    it "separates gross rewards, fees, and net value (acquisition mode)" $ do
      let Right r = compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [simpleP, happyP] g8Ledger
      map cmpCardId (crCards r) `shouldBe` [CardId "shinhan-happy", CardId "shinhan-simple-plan"]
      let [h, s] = crCards r
      cmpGrossRewards h `shouldBe` krw 14500
      cmpCardFees h `shouldBe` krw 0
      cmpNetValue h `shouldBe` krw 14500
      cmpGrossRewards s `shouldBe` krw 1748
      cmpCardFees s `shouldBe` krw 18000
      cmpNetValue s `shouldBe` krw (-16252)
      crWinner r `shouldBe` Just (CardId "shinhan-happy")
      crAdvantage r `shouldBe` Just (krw 30752)
      crMonths r `shouldBe` 1
      crFeeMode r `shouldBe` AcquisitionMode
      map cmpStatus (crCards r) `shouldBe` [Verified, Verified]
    it "changes the verdict magnitude, not the winner, in existing-portfolio mode" $ do
      let Right r = compareCards (ComparisonEnvironment (envMarch ExistingPortfolioMode) CompareVerifiedOnly) [simpleP, happyP] g8Ledger
      map cmpNetValue (crCards r) `shouldBe` [krw 14500, krw 1748]
      crAdvantage r `shouldBe` Just (krw 12752)
    it "explains each card from trace data (§46)" $ do
      let Right r = compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [simpleP, happyP] g8Ledger
          [h, _] = crCards r
          lines' = map elText (cmpExplanation h)
      lines' `shouldSatisfy` any (== "신한카드 국민행복 received ₩14,500 over 1 month (2025-03).")
      lines' `shouldSatisfy` any (== "- 온라인몰 5% 할인: ₩6,000")
      lines' `shouldSatisfy` any (== "- OTT 50% 할인: ₩3,500")
      lines' `shouldSatisfy` any (== "- 온라인 월회비 3천원 할인: ₩3,000")
      lines' `shouldSatisfy` any (== "- 병원/약국/산후조리원 5% 할인: ₩2,000")
      lines' `shouldSatisfy` any (== "- 통합할인한도 used: ₩14,500 / ₩20,000 (2025-03)")
      map elText (crExplanation r) `shouldSatisfy` any (== "Difference: 신한카드 국민행복 +₩30,752 over 신한카드 Simple Plan.")
    it "reports the monthly equivalent as a presentation convenience only" $ do
      let env = ((mkEnv (2025, 3) (2025, 6)){envFeeMode = AcquisitionMode, envMetricOverrides = envMetricOverrides (envMarch AcquisitionMode)})
          Right r = compareCards (ComparisonEnvironment env CompareVerifiedOnly) [simpleP] g8Ledger
          [s] = crCards r
      crMonths r `shouldBe` 4
      cmpNetValue s `shouldBe` krw (-16252)
      cmpMonthlyEquivalent s `shouldBe` krw (-4063)
      cmpCardFees s `shouldBe` krw 18000 -- the actual cash flow is retained
    it "serialises to JSON" $ do
      let Right r = compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [simpleP, happyP] g8Ledger
      (decode (encode r) :: Maybe Value) `shouldSatisfy` maybe False (const True)

  describe "refusals" $ do
    it "refuses unverified cards in verified mode" $ do
      let draft = programFromYaml (simpleCardHeader <> ["benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.05}}"])
      compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [happyP, draft] g8Ledger
        `shouldBe` Left (CardEvaluationFailed (CardId "test-card") (ProgramNotVerified UnverifiedProvenance))
    it "evaluates drafts in exploratory mode" $ do
      let draft = programFromYaml (simpleCardHeader <> ["benefits:", "  - {id: r, when: {merchant: coupang}, reward: {percentage_off: 0.05}}"])
          Right r = compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareExploratory) [happyP, draft] g8Ledger
      map cmpStatus (crCards r) `shouldBe` [Verified, UnverifiedProvenance]
    it "rejects empty and duplicate inputs" $ do
      compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [] g8Ledger `shouldBe` Left NoCardsToCompare
      compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareVerifiedOnly) [happyP, happyP] g8Ledger `shouldBe` Left (DuplicateCard (CardId "shinhan-happy"))
    it "rejects mixed billing currencies" $ do
      let usdCard = programFromYaml ["dsl_version: 1", "card: {id: usd-card, display_name: U, billing_currency: USD}", "benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.05}}"]
      compareCards (ComparisonEnvironment (envMarch AcquisitionMode) CompareExploratory) [happyP, usdCard] g8Ledger
        `shouldBe` Left (MixedBillingCurrencies [(CardId "shinhan-happy", KRW), (CardId "usd-card", USD)])

  describe "renderMoney" $
    it "formats won and dollars" $ do
      renderMoney (krw 14500) `shouldBe` "₩14,500"
      renderMoney (krw (-16252)) `shouldBe` "-₩16,252"
      renderMoney (usdCents 123456) `shouldBe` "$1,234.56"
      T.length (renderMoney (krw 0)) `shouldBe` 2
