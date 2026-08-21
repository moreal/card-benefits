-- | Two-card portfolio search (decision 0023): routing demands between a
-- pair of cards, with each card's 전월 실적 computed from its own routed
-- ledger — so splitting spend can genuinely lose a metric gate.
module CardEngine.PortfolioSpec (spec) where

import CardEngine.Compile
import CardEngine.Eval.Environment (FeeMode (..))
import CardEngine.Portfolio
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Money
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (sort)
import Data.Yaml qualified as Yaml
import EvalTestUtil (programFromYaml)
import Test.Hspec
import TestUtil

loadScenario :: FilePath -> IO Scenario
loadScenario rel = do
  bs <- fixturePath rel >>= BS.readFile
  either (fail . show) pure (Yaml.decodeEither' bs)

scenarioFromYaml :: [String] -> Scenario
scenarioFromYaml ls = either (error . show) id (Yaml.decodeEither' (BS8.pack (unlines ls)))

-- A card that pays 10% on restaurants but only above a 400,000원
-- previous-month metric, and a flat 1% card with no metric at all.
gatedCard :: [String]
gatedCard =
  [ "dsl_version: 1"
  , "card: {id: gated, display_name: Gated, date_basis: occurred_date}"
  , "spend_metrics:"
  , "  - {id: prev, window: previous_calendar_month, date_basis: occurred_date}"
  , "benefits:"
  , "  - id: dining"
  , "    when: {category: restaurant}"
  , "    reward: {percentage_off: 0.10}"
  , "    requires: {metric_at_least: {metric: prev, amount: {KRW: 400000}}}"
  ]

flatCard :: [String]
flatCard =
  [ "dsl_version: 1"
  , "card: {id: flat, display_name: Flat, date_basis: occurred_date}"
  , "benefits:"
  , "  - id: base"
  , "    when: {geography: domestic}"
  , "    reward: {percentage_off: 0.01}"
  ]

splitScenario :: Scenario
splitScenario =
  scenarioFromYaml
    [ "scenario_version: 1"
    , "horizon: {start_month: 2025-03, months: 2}"
    , "warmup_months: 1"
    , "fee_mode: acquisition"
    , "fixed_demands:"
    , "  - {id: d1, display_name: Restaurant A, day_of_month: 5, amount: {KRW: 250000}, merchant: rest-a, category: restaurant}"
    , "  - {id: d2, display_name: Restaurant B, day_of_month: 12, amount: {KRW: 250000}, merchant: rest-b, category: restaurant}"
    , "  - {id: other, display_name: Other, day_of_month: 20, amount: {KRW: 100000}, merchant: shop, category: general}"
    ]

spec :: Spec
spec = describe "CardEngine.Portfolio" $ do
  let env = defaultPortfolioEnvironment
      gatedP = programFromYaml gatedCard
      flatP = programFromYaml flatCard

  describe "split-실적 honesty (the pair search sees the metric effect)" $ do
    it "keeps the gated card above its metric and routes only the rest away" $ do
      let Right r = portfolio env [gatedP, flatP] splitScenario
      -- exhaustive: 3 demands ≤ the exhaustive limit
      poExhaustive (prBest r) `shouldBe` True
      -- best routing: both restaurants stay on the gated card (moving one
      -- would drop its 전월 실적 to 350,000 and lose the gate entirely);
      -- the general demand moves to the flat 1% card
      lookup "d1" (poAssignment (prBest r)) `shouldBe` Just (CardId "gated")
      lookup "d2" (poAssignment (prBest r)) `shouldBe` Just (CardId "gated")
      lookup "other" (poAssignment (prBest r)) `shouldBe` Just (CardId "flat")
      -- 10% × 500,000 × 2 months + 1% × 100,000 × 2 months
      poNet (prBest r) `shouldBe` krw 102000
      map snd (poCards (prBest r)) `shouldBe` [krw 100000, krw 2000]
      -- single best: everything on the gated card (실적 600,000)
      poNet (prSingleBest r) `shouldBe` krw 100000
      prImprovement r `shouldBe` krw 2000
    it "reports the search size honestly" $ do
      let Right r = portfolio env [gatedP, flatP] splitScenario
      prPairsEvaluated r `shouldBe` 1
      prEvaluations r `shouldSatisfy` (> 0)

  describe "real cards on the motivating scenario" $ do
    scenario <- runIO (loadScenario "scenarios/motivating-ai-household.yaml")
    happy <- runIO (loadSurfaceFixture "cards/shinhan-happy.yaml")
    simple <- runIO (loadSurfaceFixture "cards/shinhan-simple-plan.yaml")
    let Right happyP = compile defaultCompileOptions happy
        Right simpleP = compile defaultCompileOptions simple
        s = scenario{snFeeMode = ExistingPortfolioMode}
    it "degenerates to the single best card when only one program is given" $ do
      let Right r = portfolio env [happyP] s
      prPairsEvaluated r `shouldBe` 0
      map fst (poCards (prBest r)) `shouldBe` [CardId "shinhan-happy"]
      prImprovement r `shouldBe` krw 0
    it "routes the USD subscription to the overseas-rewarding card" $ do
      let Right r = portfolio env{pfExhaustiveLimit = 12} [happyP, simpleP] s
      poExhaustive (prBest r) `shouldBe` True
      sort (map fst (poCards (prBest r))) `shouldBe` [CardId "shinhan-happy", CardId "shinhan-simple-plan"]
      lookup "claude" (poAssignment (prBest r)) `shouldBe` Just (CardId "shinhan-simple-plan")
      -- Netflix (OTT 50%) has no business leaving 국민행복
      lookup "netflix" (poAssignment (prBest r)) `shouldBe` Just (CardId "shinhan-happy")
      prImprovement r `shouldSatisfy` (\m -> moneyMinorUnits m > 0)

  describe "failure modes are explicit" $ do
    it "refuses an empty demand list" $ do
      let s0 = splitScenario{snDemands = []}
      portfolio env [gatedP, flatP] s0 `shouldBe` Left PortfolioNoDemands
    it "refuses more demands than the declared bound" $
      portfolio env{pfMaxDemands = 2} [gatedP, flatP] splitScenario
        `shouldBe` Left (PortfolioTooManyDemands 3 2)
    it "refuses an empty card list" $
      portfolio env [] splitScenario `shouldBe` Left PortfolioNoCards
