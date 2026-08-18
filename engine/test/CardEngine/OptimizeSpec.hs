-- | Phase 10: finite exact optimizer — dominance, demand conservation,
-- card assignment, payment alternatives, and explicit failure modes.
module CardEngine.OptimizeSpec (spec) where

import CardEngine.Compile
import CardEngine.Eval.Environment (FeeMode (..))
import CardEngine.Optimize
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Money
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Yaml qualified as Yaml
import Test.Hspec
import Test.Hspec.QuickCheck (modifyMaxSuccess, prop)
import Test.QuickCheck
import TestUtil

loadScenario :: FilePath -> IO Scenario
loadScenario rel = do
  bs <- fixturePath rel >>= BS.readFile
  either (fail . show) pure (Yaml.decodeEither' bs)

setDemand :: Text -> (Demand -> Demand) -> Scenario -> Scenario
setDemand did f s = s{snDemands = [if dmId d == did then f d else d | d <- snDemands s]}

allowCard :: Demand -> Demand
allowCard d = d{dmFlexibility = (dmFlexibility d){flCardAssignment = True}}

spec :: Spec
spec = describe "CardEngine.Optimize" $ do
  scenario <- runIO (loadScenario "scenarios/motivating-ai-household.yaml")
  happy <- runIO (loadSurfaceFixture "cards/shinhan-happy.yaml")
  simple <- runIO (loadSurfaceFixture "cards/shinhan-simple-plan.yaml")
  let Right happyP = compile defaultCompileOptions happy
      Right simpleP = compile defaultCompileOptions simple
      portfolio = [happyP, simpleP]
      twoCards =
        setDemand "claude" allowCard $
          scenario{snCardsOwned = [CardId "shinhan-happy", CardId "shinhan-simple-plan"], snFeeMode = ExistingPortfolioMode}

  describe "enumeration" $ do
    it "enumerates exactly the declared choices" $
      length (enumeratePlans scenario) `shouldBe` 18 -- chatgpt 2 × online-goods (3 batch counts × 3 dates)
    it "keeps every enumerated plan legal" $
      mapM_ (\p -> validatePlan scenario p `shouldBe` []) (enumeratePlans scenario)
    it "measures complexity as deviations from the baseline" $ do
      let base = baselinePlan scenario
      planComplexity base base `shouldBe` 0
      let Plan cs = base
          tweaked = Plan [if dcDemand c == "online-goods" then c{dcBatches = 2, dcDayShift = 10} else c | c <- cs]
      planComplexity base tweaked `shouldBe` 2

  describe "card assignment across an owned portfolio" $ do
    it "moves the USD subscription to the card that rewards overseas spend and batches Coupang" $ do
      let Right r = optimize defaultOptimizationEnvironment portfolio twoCards
          bestChoices = Map.fromList [(dcDemand c, c) | c <- planChoices (poPlan (orBest r))]
      dcCard <$> Map.lookup "claude" bestChoices `shouldBe` Just (Just (CardId "shinhan-simple-plan"))
      dcCard <$> Map.lookup "online-goods" bestChoices `shouldBe` Just (Just (CardId "shinhan-happy"))
      dcBatches <$> Map.lookup "online-goods" bestChoices `shouldBe` Just 2
      -- Claude 2% (₩5,400/month; fees are identical on both cards) + Coupang batching (₩3,000/month)
      orImprovement r `shouldBe` krw 100800
      orImprovementPerMonth r `shouldBe` krw 8400
      orDemandConserved r `shouldBe` True
      map ssKind (orStrategy r) `shouldSatisfy` (\ks -> "card" `elem` ks && "batching" `elem` ks)
    it "charges each owned card's own fees and metrics on its own ledger" $ do
      let Right r = optimize defaultOptimizationEnvironment portfolio twoCards
      map coCard (poCards (orBest r)) `shouldBe` [CardId "shinhan-happy", CardId "shinhan-simple-plan"]
      -- existing-portfolio mode: annual fees are sunk
      map coCardFees (poCards (orBest r)) `shouldBe` [krw 0, krw 0]
    it "prefers the simpler plan among financially equal ones" $ do
      let Right r = optimize defaultOptimizationEnvironment [happyP] scenario
          Just online = lookup "online-goods" [(dcDemand c, c) | c <- planChoices (poPlan (orBest r))]
      dcDayShift online `shouldBe` 0

  describe "failure modes are explicit" $ do
    it "requires owned cards" $
      optimize defaultOptimizationEnvironment portfolio scenario{snCardsOwned = []} `shouldBe` Left NoOwnedCards
    it "requires every owned card to be in the portfolio" $
      optimize defaultOptimizationEnvironment [happyP] twoCards `shouldBe` Left (CardNotInPortfolio (CardId "shinhan-simple-plan"))
    it "refuses search spaces above the declared limit instead of truncating" $
      case optimize defaultOptimizationEnvironment{oeMaxPlans = 10} [happyP] scenario of
        Left (SearchSpaceTooLarge n limit) -> (n, limit) `shouldBe` (18, 10)
        other -> expectationFailure (show (fmap orPlansEvaluated other))
    it "refuses unverified cards when verified-only" $ do
      let draft = programFromYamlLocal
      optimize defaultOptimizationEnvironment [draft] scenario{snCardsOwned = [CardId "test-card"]}
        `shouldSatisfy` \case
          Left (OptimizationEvaluationFailed (CardId "test-card") _) -> True
          _ -> False

  describe "properties" $ modifyMaxSuccess (const 40) $ do
    prop "dominance: the chosen plan is never worse than the baseline" $ \(Positive living) ->
      let s = setDemand "living" (\d -> d{dmAmount = RequiredExact (krw (fromIntegral (living `mod` 900000 :: Int)))}) twoCards
       in case optimize defaultOptimizationEnvironment portfolio s of
            Left err -> counterexample (show err) False
            Right r -> property (moneyMinorUnits (poNetValue (orBest r)) >= moneyMinorUnits (poNetValue (orBaseline r)))
    prop "demand conservation: every candidate fulfils exactly the baseline demand items" $ \(Positive living) ->
      let s = setDemand "living" (\d -> d{dmAmount = RequiredExact (krw (fromIntegral (living `mod` 900000 :: Int)))}) twoCards
       in conjoin
            [ counterexample (show p) (fmap (demandConserved s p) (generateAssignedLedgers s p) === Right True)
            | p <- enumeratePlans s
            ]
  where
    programFromYamlLocal =
      case compileYaml defaultCompileOptions "dsl_version: 1\ncard: {id: test-card, display_name: T, date_basis: occurred_date}\nbenefits:\n  - {id: r, when: {merchant: coupang}, reward: {percentage_off: 0.05}}\n" of
        Left e -> error (show e)
        Right p -> p
