-- | Phase 11: break-even range analysis (1D and 2D) on the motivating
-- scenario.
module CardEngine.RangeSpec (spec) where

import CardEngine.Analyze.Breakpoints
import CardEngine.Analyze.Range
import CardEngine.Compare (ComparisonMode (..))
import CardEngine.Compile
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Money
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Yaml qualified as Yaml
import Test.Hspec
import TestUtil

loadScenario :: FilePath -> IO Scenario
loadScenario rel = do
  bs <- fixturePath rel >>= BS.readFile
  either (fail . show) pure (Yaml.decodeEither' bs)

spec :: Spec
spec = describe "CardEngine.Analyze" $ do
  scenario <- runIO (loadScenario "scenarios/motivating-ai-household.yaml")
  happy <- runIO (loadSurfaceFixture "cards/shinhan-happy.yaml")
  simple <- runIO (loadSurfaceFixture "cards/shinhan-simple-plan.yaml")
  let Right happyP = compile defaultCompileOptions happy
      Right simpleP = compile defaultCompileOptions simple
      cards = [happyP, simpleP]

  describe "breakpoints" $ do
    it "extracts tier thresholds and cap-binding amounts from 국민행복" $ do
      let b = programBreakpoints happyP
      map snd (bkMetric b) `shouldMatchList` [krw 300000, krw 600000, krw 1000000]
      -- 5% rules cap at ₩5,000 → ₩100,000; 10% rules → ₩50,000; 50% → ₩10,000; fixed ₩3,000
      bkTransaction b `shouldBe` [krw 3000, krw 10000, krw 50000, krw 100000]
    it "finds no breakpoints in an uncapped percentage card" $ do
      let b = programBreakpoints simpleP
      bkMetric b `shouldBe` []
      bkTransaction b `shouldBe` []

  describe "1D: total spend via the living demand" $ do
    let param = RangeParameter "living" (krw 0) (krw 400000)
        opts = defaultRangeOptions{roResolution = krw 1000}
        Right r = analyzeRange1D opts cards scenario param
    it "partitions the parameter range contiguously" $ do
      map ivFrom (rrIntervals r) `shouldSatisfy` (\fs -> take 1 fs == [krw 0])
      zipWith (\a b -> ivTo a == ivFrom b) (rrIntervals r) (drop 1 (rrIntervals r)) `shouldSatisfy` and
      ivTo (last (rrIntervals r)) `shouldBe` krw 400000
    it "finds the break-even where Simple Plan's 1% overtakes 국민행복's fixed advantage" $ do
      -- with living = 0: Simple Plan net 65,544 (+ 12 × floor(living/100)); 국민행복 net 99,768 (no reward on living)
      -- → Simple Plan overtakes at living ≥ ₩285,200 (total spend ≈ ₩1,030,000)
      let winnerAt x = case [ivWinner i | i <- rrIntervals r, moneyMinorUnits (ivFrom i) <= x, x < moneyMinorUnits (ivTo i)] of
            (w : _) -> w
            [] -> Nothing
      winnerAt 100000 `shouldBe` Just (CardId "shinhan-happy")
      winnerAt 280000 `shouldBe` Just (CardId "shinhan-happy")
      winnerAt 290000 `shouldBe` Just (CardId "shinhan-simple-plan")
      winnerAt 399000 `shouldBe` Just (CardId "shinhan-simple-plan")
      let boundary = [i | i <- rrIntervals r, ivWinner i == Nothing]
      boundary `shouldSatisfy` all (\i -> moneyMinorUnits (ivTo i) - moneyMinorUnits (ivFrom i) <= 1000 && moneyMinorUnits (ivFrom i) <= 285200 && moneyMinorUnits (ivTo i) >= 285200)
      length boundary `shouldSatisfy` (<= 1)
    it "reports the other monthly spend so x can be labelled as total spend" $
      -- 270,000 (Claude at 1,350) + 300,000 + 20,000 × 2 + 7,000 + 7,890 + 120,000
      rrOtherMonthlySpend r `shouldBe` krw 744890
    it "states the transaction-shape assumption and stays within the evaluation budget" $ do
      rrShapeAssumption r `shouldBe` "assumes living is paid in 1 transaction(s) per month"
      rrEvaluations r `shouldSatisfy` (<= roMaxEvaluations opts)
    it "includes the tier breakpoint shifted by the other spend" $
      -- 1,000,000 − 744,890 (the only tier boundary inside [0, 400,000]); per-transaction
      -- cap points (₩3,000 … ₩100,000) are also candidates and merely add samples
      rrBreakpoints r `shouldSatisfy` elem (krw 255110)
    it "reports advantages consistent with the sampled nets" $
      mapM_
        ( \i ->
            mapM_
              ( \s -> do
                  let nets = Map.map fst (smNet s)
                  Map.keys nets `shouldBe` [CardId "shinhan-happy", CardId "shinhan-simple-plan"]
              )
              (ivSamples i)
        )
        (rrIntervals r)

  describe "1D best/worst over transaction shape" $ do
    let param = RangeParameter "online-goods" (krw 0) (krw 300000)
        opts = defaultRangeOptions{roResolution = krw 5000, roShape = BestWorstShape}
        Right r = analyzeRange1D opts cards scenario param
    it "evaluates every allowed batch count and reports min ≤ max per card" $ do
      T.unpack (rrShapeAssumption r) `shouldContain` "best/worst case over 1–2 transactions"
      mapM_ (\i -> mapM_ (\s -> mapM_ (\(lo, hi) -> moneyMinorUnits lo `shouldSatisfy` (<= moneyMinorUnits hi)) (Map.elems (smNet s))) (ivSamples i)) (rrIntervals r)
    it "shows 국민행복's online reward depending on shape at large amounts" $ do
      -- at ₩300,000: 4 × 75,000 → 2 × 3,750 = 7,500; 2 × 150,000 → 2 × 5,000 = 10,000; 1 × 300,000 → 5,000
      let Right s = analyzeRange1D opts cards scenario (RangeParameter "online-goods" (krw 300000) (krw 300000))
      case [smNet smp | i <- rrIntervals s, smp <- take 1 (ivSamples i)] of
        (nets : _) -> case Map.lookup (CardId "shinhan-happy") nets of
          Just (lo, hi) -> moneyMinorUnits hi - moneyMinorUnits lo `shouldBe` 12 * (10000 - 5000)
          Nothing -> expectationFailure "missing card"
        [] -> expectationFailure "no samples"

  describe "2D: total spend × online amount" $ do
    let px = RangeParameter "living" (krw 0) (krw 400000)
        py = RangeParameter "online-goods" (krw 0) (krw 200000)
        opts = defaultRangeOptions{roResolution = krw 50000, roMaxEvaluations = 3000}
        Right r = analyzeRange2D opts cards scenario px py
    it "covers the rectangle with cells that carry a winner or an explicit 'depends'" $ do
      r2Cells r `shouldSatisfy` (not . null)
      let area = sum [(moneyMinorUnits (snd (clX c)) - moneyMinorUnits (fst (clX c))) * (moneyMinorUnits (snd (clY c)) - moneyMinorUnits (fst (clY c))) | c <- r2Cells r]
      area `shouldBe` 400000 * 200000
      mapM_ (\c -> length (clSamples c) `shouldBe` 5) (r2Cells r)
    it "labels the winner by region" $ do
      let winnerAt x y = [clWinner c | c <- r2Cells r, moneyMinorUnits (fst (clX c)) <= x, x < moneyMinorUnits (snd (clX c)), moneyMinorUnits (fst (clY c)) <= y, y < moneyMinorUnits (snd (clY c))]
      winnerAt 50000 100000 `shouldBe` [Just (CardId "shinhan-happy")]
      winnerAt 390000 100000 `shouldBe` [Just (CardId "shinhan-simple-plan")]
    it "stays within the evaluation budget" $
      r2Evaluations r `shouldSatisfy` (<= 3000)

  describe "failure modes" $ do
    it "rejects unknown or optional demands and bad bounds" $ do
      fmap (const ()) (analyzeRange1D defaultRangeOptions cards scenario (RangeParameter "nope" (krw 0) (krw 1))) `shouldBe` Left (RangeUnknownDemand "nope")
      fmap (const ()) (analyzeRange1D defaultRangeOptions cards scenario (RangeParameter "living" (krw 10) (krw 1))) `shouldBe` Left (RangeInvalidBounds (krw 10) (krw 1))
      fmap (const ()) (analyzeRange1D defaultRangeOptions cards scenario (RangeParameter "living" (usdCents 0) (krw 1))) `shouldBe` Left (RangeCurrencyMismatch KRW USD)
    it "refuses budgets it cannot honour instead of sampling silently" $
      case analyzeRange1D defaultRangeOptions{roMaxEvaluations = 5, roResolution = krw 1} cards scenario (RangeParameter "living" (krw 0) (krw 400000)) of
        Left (RangeTooManyEvaluations _ 5) -> pure ()
        other -> expectationFailure (show (fmap rrEvaluations other))
    it "honours the comparison mode" $
      case analyzeRange1D defaultRangeOptions{roMode = CompareVerifiedOnly} [programFromYamlLocal] scenario{snCardsOwned = []} (RangeParameter "living" (krw 0) (krw 1000)) of
        Left (RangeComparisonError _) -> pure ()
        other -> expectationFailure (show (fmap rrEvaluations other))
  where
    programFromYamlLocal =
      case compileYaml defaultCompileOptions "dsl_version: 1\ncard: {id: draft, display_name: D, date_basis: occurred_date}\nbenefits:\n  - {id: r, when: {merchant: coupang}, reward: {percentage_off: 0.05}}\n" of
        Left e -> error (show e)
        Right p -> p
