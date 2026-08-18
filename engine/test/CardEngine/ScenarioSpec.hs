-- | Phase 9: Spend Scenario DSL and ledger generation.
module CardEngine.ScenarioSpec (spec) where

import CardEngine.Compare
import CardEngine.Compile
import CardEngine.Eval.Environment
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Predicate (Weekday (..))
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (decode, encode)
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Time (DayOfWeek (..))
import Data.Yaml qualified as Yaml
import Test.Hspec
import Test.Hspec.QuickCheck (prop)
import Test.QuickCheck
import TestUtil

loadScenario :: FilePath -> IO Scenario
loadScenario rel = do
  bs <- fixturePath rel >>= BS.readFile
  either (fail . show) pure (Yaml.decodeEither' bs)

spec :: Spec
spec = describe "CardEngine.Scenario" $ do
  scenario <- runIO (loadScenario "scenarios/motivating-ai-household.yaml")
  happy <- runIO (loadSurfaceFixture "cards/shinhan-happy.yaml")
  simple <- runIO (loadSurfaceFixture "cards/shinhan-simple-plan.yaml")
  let Right happyP = compile defaultCompileOptions happy
      Right simpleP = compile defaultCompileOptions simple

  describe "parsing" $ do
    it "parses the motivating fixture" $ do
      snId scenario `shouldBe` Just "motivating-ai-household"
      hzMonths (snHorizon scenario) `shouldBe` 12
      map dmId (snDemands scenario) `shouldBe` ["living", "claude", "chatgpt", "hospital-a", "hospital-b", "netflix", "coupang-wow", "online-goods"]
      validateScenario scenario `shouldBe` []
    it "round-trips through JSON" $
      decode (encode scenario) `shouldBe` Just scenario
    it "distinguishes required, ranged, and optional demand" $ do
      demandBaseline (RequiredExact (krw 10)) `shouldBe` Just (krw 10)
      demandBaseline (RequiredRange (krw 10) (krw 20)) `shouldBe` Just (krw 10)
      demandBaseline (OptionalUpTo (krw 10)) `shouldBe` Nothing
    it "rejects unknown keys and bad batching" $ do
      let bad = Yaml.decodeEither' "scenario_version: 1\nhorizon: {start_month: 2025-03, months: 1}\nfixed_demands:\n  - {id: a, amount: {KRW: 1}, merchant: m, formula: x}\n" :: Either Yaml.ParseException Scenario
      either (const True) (const False) bad `shouldBe` True
      let Right s = Yaml.decodeEither' "scenario_version: 1\nhorizon: {start_month: 2025-03, months: 1}\nflexible_demands:\n  - {id: a, total_amount: {KRW: 1}, merchant: m, flexibility: {batching: {allowed: true, min_batches: 3, max_batches: 2}}}\n"
      validateScenario s `shouldBe` [InvalidBatching "a"]

  describe "time of day and weekday" $ do
    let parse t = Yaml.decodeEither' t :: Either Yaml.ParseException Scenario
        base = "scenario_version: 1\nhorizon: {start_month: 2025-03, months: 1}\nwarmup_months: 0\nfixed_demands:\n"
    it "defaults to noon on the planned day" $ do
      let Right s = parse (base <> "  - {id: a, amount: {KRW: 1000}, merchant: m}\n")
          [d] = snDemands s
      dmTimeOfDay d `shouldBe` noon
      dmWeekday d `shouldBe` Nothing
    it "parses time_of_day and weekday and round-trips them" $ do
      let Right s = parse (base <> "  - {id: a, amount: {KRW: 1000}, merchant: m, time_of_day: \"22:30\", weekday: saturday}\n")
          [d] = snDemands s
      dmTimeOfDay d `shouldBe` PurchaseTime (22 * 60 + 30)
      dmWeekday d `shouldBe` Just (Weekday Saturday)
      decode (encode s) `shouldBe` Just s
    it "rejects malformed times and unknown weekdays" $ do
      either (const True) (const False) (parse (base <> "  - {id: a, amount: {KRW: 1}, merchant: m, time_of_day: \"25:00\"}\n")) `shouldBe` True
      either (const True) (const False) (parse (base <> "  - {id: a, amount: {KRW: 1}, merchant: m, time_of_day: \"24:00\"}\n")) `shouldBe` True
      either (const True) (const False) (parse (base <> "  - {id: a, amount: {KRW: 1}, merchant: m, weekday: someday}\n")) `shouldBe` True
    it "stamps purchases at the declared local time" $ do
      let Right s = parse (base <> "  - {id: night, amount: {KRW: 1000}, merchant: m, day_of_month: 5, time_of_day: \"22:30\"}\n")
          Right ledger = generateLedger s (baselinePlan s)
          [t] = ledgerTransactions ledger
      renderInstant (txOccurredAt t) `shouldBe` "2025-03-05T13:30:00Z" -- 22:30 KST
      fmap renderInstant (txPostedAt t) `shouldBe` Just "2025-03-07T13:30:00Z"
    it "moves each batch to the nearest declared weekday on or after its day" $ do
      -- 2025-03-01 is a Saturday: days 1, 10, 19, 28 → Saturdays 1, 15, 22, 29
      let Right s = parse (base <> "  - {id: dine, amount: {KRW: 80000}, merchant: bistro, category: restaurant, day_of_month: 1, weekday: saturday, flexibility: {batching: {current_batches: 4}, date_window: {days: 27}}}\n")
          Right ledger = generateLedger s (baselinePlan s)
          txs = ledgerTransactions ledger
      map (localDayOf kstOffset . txOccurredAt) txs `shouldBe` map (\d -> read ("2025-03-" <> (if d < 10 then "0" else "") <> show d)) [1, 15, 22, 29 :: Int]
      map txBilledAmount txs `shouldBe` replicate 4 (krw 20000)
    it "falls back to the nearest earlier weekday at the end of the month" $ do
      -- 2025-03-31 is a Monday; the nearest Sunday on/after it is outside the month → 30th
      let Right s = parse (base <> "  - {id: a, amount: {KRW: 1000}, merchant: m, day_of_month: 31, weekday: sunday}\n")
          Right ledger = generateLedger s (baselinePlan s)
          [t] = ledgerTransactions ledger
      localDayOf kstOffset (txOccurredAt t) `shouldBe` read "2025-03-30"
    it "lets time-of-day rules see the declared time (Mr.Life night online discount)" $ do
      mrlife <- loadSurfaceFixture "cards/shinhan-mrlife.yaml"
      let Right mrlifeP = compile defaultCompileOptions mrlife
          text =
            "scenario_version: 1\nhorizon: {start_month: 2025-03, months: 1}\nwarmup_months: 1\nfee_mode: existing_portfolio\nfixed_demands:\n"
              <> "  - {id: living, amount: {KRW: 600000}, merchant: general-living, category: general, day_of_month: 10}\n"
              <> "  - {id: shop-noon, amount: {KRW: 50000}, merchant: coupang, day_of_month: 12}\n"
              <> "  - {id: shop-night, amount: {KRW: 50000}, merchant: coupang, day_of_month: 14, time_of_day: \"22:00\"}\n"
          Right s = parse text
          Right r = compareScenario CompareVerifiedOnly [mrlifeP] s
          [c] = crCards r
          (march : _) = evPeriods (cmpEvaluation c)
      -- only the 22:00 purchase matches Night 할인 (21:00–09:00): 10% capped at ₩1,000
      Map.toList (psRuleTotals march) `shouldBe` [(RuleId "night-online-shopping", krw 1000)]

  describe "baseline ledger" $ do
    let Right ledger = generateLedger scenario (baselinePlan scenario)
        txs = ledgerTransactions ledger
    it "generates warm-up plus horizon months with every demand" $ do
      -- 13 months × (7 fixed + 4 batches)
      length txs `shouldBe` 13 * 11
      Map.keys (Map.fromList [(monthKeyOf kstOffset (txOccurredAt t), ()) | t <- txs]) `shouldBe` monthKeysBetween (MonthKey 2025 2) (MonthKey 2026 2)
    it "conserves demand: batches sum to the declared total" $
      Map.lookup "online-goods" (demandTotals ledger) `shouldBe` Just (krw (120000 * 13))
    it "spreads batches across the declared window and stamps posted dates" $ do
      let batches = [t | t <- txs, monthKeyOf kstOffset (txOccurredAt t) == MonthKey 2025 3, merchantId (txMerchant t) == MerchantId "coupang"]
      map (localDayOf kstOffset . txOccurredAt) batches `shouldBe` map (\d -> read ("2025-03-" <> (if d < 10 then "0" else "") <> show d)) [8, 14, 21, 28 :: Int]
      map txBilledAmount batches `shouldBe` replicate 4 (krw 30000)
      map (fmap (localDayOf kstOffset) . txPostedAt) batches `shouldBe` map (\d -> Just (read ("2025-03-" <> show d))) [10, 16, 23, 30 :: Int]
    it "uses the default payment alternative in the baseline" $ do
      let [chatgpt] = [t | t <- txs, txId t == TransactionId "chatgpt-2025-03-1"]
      txGeography chatgpt `shouldBe` Domestic
      txBilledAmount chatgpt `shouldBe` krw 300000
    it "is deterministic" $
      generateLedger scenario (baselinePlan scenario) `shouldBe` Right ledger

  describe "plans" $ do
    it "can choose a supplied alternative and a legal batch count" $ do
      let plan = Plan (map tweak (planChoices (baselinePlan scenario)))
          tweak c
            | dcDemand c == "chatgpt" = c{dcAlternative = Just "chatgpt-usd"}
            | dcDemand c == "online-goods" = c{dcBatches = 2, dcDayShift = 5}
            | otherwise = c
          Right ledger = generateLedger scenario plan
          txs = ledgerTransactions ledger
          [chatgpt] = [t | t <- txs, txId t == TransactionId "chatgpt-2025-03-1"]
      txGeography chatgpt `shouldBe` Overseas
      txBilledAmount chatgpt `shouldBe` usdCents 20000
      length [t | t <- txs, monthKeyOf kstOffset (txOccurredAt t) == MonthKey 2025 3, merchantId (txMerchant t) == MerchantId "coupang"] `shouldBe` 2
      Map.lookup "online-goods" (demandTotals ledger) `shouldBe` Just (krw (120000 * 13))
    it "rejects choices outside the declared flexibility" $ do
      let base = planChoices (baselinePlan scenario)
          withBatches n = Plan (map (\c -> if dcDemand c == "online-goods" then c{dcBatches = n} else c) base)
          withShift n = Plan (map (\c -> if dcDemand c == "online-goods" then c{dcDayShift = n} else c) base)
          fixedBatch = Plan (map (\c -> if dcDemand c == "netflix" then c{dcBatches = 2} else c) base)
          badAlt = Plan (map (\c -> if dcDemand c == "chatgpt" then c{dcAlternative = Just "chatgpt-eur"} else c) base)
          badCard = Plan (map (\c -> if dcDemand c == "online-goods" then c{dcCard = Just (CardId "someone-elses-card")} else c) base)
      validatePlan scenario (withBatches 3) `shouldBe` [BatchCountNotAllowed "online-goods" 3]
      validatePlan scenario (withShift 21) `shouldBe` [DateShiftOutsideWindow "online-goods" 21]
      validatePlan scenario fixedBatch `shouldBe` [BatchCountNotAllowed "netflix" 2]
      validatePlan scenario badAlt `shouldBe` [UnknownAlternative "chatgpt" "chatgpt-eur"]
      validatePlan scenario badCard `shouldBe` [CardNotOwned "online-goods" (CardId "someone-elses-card")]
    prop "demand conservation: any legal batch count and shift preserves totals" $ \(Positive k) (NonNegative sh) ->
      let n = 1 + k `mod` 2
          shift = sh `mod` 21
          plan = Plan (map (\c -> if dcDemand c == "online-goods" then c{dcBatches = n, dcDayShift = shift} else c) (planChoices (baselinePlan scenario)))
       in fmap demandTotals (generateLedger scenario plan) === fmap demandTotals (generateLedger scenario (baselinePlan scenario))

  describe "comparison on the motivating scenario (baseline)" $ do
    let Right r = compareScenario CompareVerifiedOnly [happyP, simpleP] scenario
        byId cid = case [c | c <- crCards r, cmpCardId c == cid] of
          (c : _) -> c
          [] -> error ("card missing from comparison: " <> show cid)
        happyC = byId (CardId "shinhan-happy")
        simpleC = byId (CardId "shinhan-simple-plan")
    it "feeds the first analysed month from the warm-up month's spend" $ do
      let ev = cmpEvaluation happyC
      take 1 [mtValue mt | PeriodOpened m mts _ <- evTrace ev, m == MonthKey 2025 3, mt <- mts] `shouldBe` [krw 894890]
      take 1 [puCapacity u | ps <- evPeriods ev, psPeriod ps == MonthKey 2025 3, u <- psPools ps] `shouldBe` [krw 20000]
    it "matches the hand calculation for 국민행복 (₩11,500 / month)" $ do
      -- hospital 2 × 1,000 + Netflix 3,500 + Wow 3,000 + first two Coupang orders 2 × 1,500
      map psGrossRewards (evPeriods (cmpEvaluation happyC)) `shouldBe` replicate 12 (krw 11500)
      cmpGrossRewards happyC `shouldBe` krw 138000
      cmpForeignFees happyC `shouldBe` krw (12 * 3186) -- Claude ₩270,000 × (1% + 0.18%)
      cmpCardFees happyC `shouldBe` krw 0
      cmpNetValue happyC `shouldBe` krw 99768
    it "matches the hand calculation for Simple Plan (₩11,648 / month)" $ do
      -- domestic 1% per transaction: 1,500 + 3,000 + 200 + 200 + 70 + 78 + 4 × 300 = 6,248; overseas 2% × 270,000 = 5,400
      map psGrossRewards (evPeriods (cmpEvaluation simpleC)) `shouldBe` replicate 12 (krw 11648)
      cmpCardFees simpleC `shouldBe` krw 18000
      cmpForeignFees simpleC `shouldBe` krw (12 * 3186)
      cmpNetValue simpleC `shouldBe` krw 83544
    it "declares the winner with an explicit advantage" $ do
      crWinner r `shouldBe` Just (CardId "shinhan-happy")
      crAdvantage r `shouldBe` Just (krw 16224)
      crMonths r `shouldBe` 12
      crFeeMode r `shouldBe` AcquisitionMode
