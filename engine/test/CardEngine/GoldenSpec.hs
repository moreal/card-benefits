-- | Data-driven golden scenarios (ARCHITECTURE.md §38). Each
-- @fixtures/golden/*.json@ file names a card fixture and one or more cases
-- with an environment, a ledger, and hand-calculated expectations.
--
-- G12 (provenance) is enforced here for every case: every rule that
-- contributed money must carry provenance.
module CardEngine.GoldenSpec (spec) where

import CardEngine.Compare
import CardEngine.Compile
import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error (EvalError)
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Optimize
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (Ledger)
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus)
import CardEngine.Types.Time (MonthKey)
import Data.Aeson
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString qualified as BS
import Data.List (isSuffixOf, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Yaml qualified as Yaml
import System.Directory (listDirectory)
import System.FilePath ((</>))
import Test.Hspec
import TestUtil

data GoldenFile = GoldenFile
  { gfId :: Text
  , gfTitle :: Text
  , gfCard :: Maybe FilePath
  , gfScenario :: Maybe FilePath
  , gfCards :: [FilePath]
  , gfExpectedStatus :: Maybe VerificationStatus
  , gfAssumptions :: [Assumption]
  , gfCases :: [GoldenCase]
  , gfScenarioCases :: [ScenarioCase]
  }

instance FromJSON GoldenFile where
  parseJSON = withObject "GoldenFile" $ \o -> do
    scenario <- o .:? "scenario"
    GoldenFile
      <$> o .: "id"
      <*> o .: "title"
      <*> o .:? "card"
      <*> pure scenario
      <*> o .:? "cards" .!= []
      <*> o .:? "expected_program_status"
      <*> o .:? "assumptions" .!= []
      <*> (if isNothing scenario then o .: "cases" else pure [])
      <*> (if isJust scenario then o .: "cases" else pure [])

data ScenarioCase = ScenarioCase
  { scId :: Text
  , scPlanOverrides :: [DemandChoice]
  , scFeeMode :: Maybe FeeMode
  , scExpected :: Maybe ExpectedComparison
  , scOptimize :: Bool
  , scExpectedOptimization :: Maybe ExpectedOptimization
  }

instance FromJSON ScenarioCase where
  parseJSON = withObject "ScenarioCase" $ \o ->
    ScenarioCase
      <$> o .: "id"
      <*> o .:? "plan_overrides" .!= []
      <*> o .:? "fee_mode"
      <*> o .:? "expected_comparison"
      <*> o .:? "optimize" .!= False
      <*> o .:? "expected_optimization"

data ExpectedOptimization = ExpectedOptimization
  { eoImprovement :: Maybe Money
  , eoImprovementPerMonth :: Maybe Money
  , eoPlansEvaluated :: Maybe Int
  , eoConserved :: Maybe Bool
  , eoBaselineNet :: Maybe Money
  , eoBestNet :: Maybe Money
  , eoBestChoices :: [DemandChoice]
  , eoStrategyKinds :: Maybe [Text]
  , eoDemandTotals :: Maybe (Map.Map Text Money)
  , eoAbsentDemands :: [Text]
  }

instance FromJSON ExpectedOptimization where
  parseJSON = withObject "ExpectedOptimization" $ \o ->
    ExpectedOptimization
      <$> o .:? "improvement"
      <*> o .:? "improvement_per_month"
      <*> o .:? "plans_evaluated"
      <*> o .:? "demand_conserved"
      <*> o .:? "baseline_net"
      <*> o .:? "best_net"
      <*> o .:? "best_choices" .!= []
      <*> o .:? "strategy_kinds"
      <*> o .:? "demand_totals"
      <*> o .:? "absent_demands" .!= []

data ExpectedCard = ExpectedCard
  { ecCard :: CardId
  , ecGross :: Maybe Money
  , ecCardFees :: Maybe Money
  , ecForeignFees :: Maybe Money
  , ecNet :: Maybe Money
  , ecMonthlyGross :: Maybe Money
  }

instance FromJSON ExpectedCard where
  parseJSON = withObject "ExpectedCard" $ \o ->
    ExpectedCard <$> o .: "card_id" <*> o .:? "gross_rewards" <*> o .:? "card_fees" <*> o .:? "foreign_fees" <*> o .:? "net_value" <*> o .:? "monthly_gross"

data ExpectedComparison = ExpectedComparison
  { ecmWinner :: Maybe CardId
  , ecmAdvantage :: Maybe Money
  , ecmMonths :: Maybe Int
  , ecmCards :: [ExpectedCard]
  }

instance FromJSON ExpectedComparison where
  parseJSON = withObject "ExpectedComparison" $ \o ->
    ExpectedComparison <$> o .:? "winner" <*> o .:? "advantage" <*> o .:? "months" <*> o .:? "cards" .!= []

data GoldenCase = GoldenCase
  { gcId :: Text
  , gcEnvironment :: EvalEnvironment
  , gcLedger :: Ledger
  , gcExpected :: Maybe Expected
  , gcExpectedError :: Maybe Text
  }

instance FromJSON GoldenCase where
  parseJSON = withObject "GoldenCase" $ \o ->
    GoldenCase <$> o .: "id" <*> o .:? "environment" .!= defaultEnvironment <*> o .: "ledger" <*> o .:? "expected" <*> o .:? "expected_error"

data ExpectedReward = ExpectedReward
  { erTransaction :: TransactionId
  , erRule :: RuleId
  , erAmount :: Money
  , erPosition :: Maybe Int
  , erRaw :: Maybe Money
  , erPoolBefore :: Maybe Money
  }

instance FromJSON ExpectedReward where
  parseJSON = withObject "ExpectedReward" $ \o ->
    ExpectedReward <$> o .: "transaction_id" <*> o .: "rule_id" <*> o .: "amount" <*> o .:? "position" <*> o .:? "raw_reward" <*> o .:? "pool_remaining_before"

data ExpectedOutcome = ExpectedOutcome
  { eoTransaction :: TransactionId
  , eoRule :: RuleId
  , eoReason :: Text
  , eoPosition :: Maybe Int
  , eoLimit :: Maybe Int
  }

instance FromJSON ExpectedOutcome where
  parseJSON = withObject "ExpectedOutcome" $ \o ->
    ExpectedOutcome <$> o .: "transaction_id" <*> o .: "rule_id" <*> o .: "reason" <*> o .:? "position" <*> o .:? "limit"

data ExpectedPeriod = ExpectedPeriod
  { epPeriod :: MonthKey
  , epGross :: Maybe Money
  , epRuleTotals :: Maybe (Map RuleId Money)
  , epPools :: Maybe [PoolUsage]
  , epMetrics :: Maybe [ExpectedMetric]
  }

instance FromJSON ExpectedPeriod where
  parseJSON = withObject "ExpectedPeriod" $ \o ->
    ExpectedPeriod <$> o .: "period" <*> o .:? "gross_rewards" <*> o .:? "rule_totals" <*> o .:? "pools" <*> o .:? "metrics"

data ExpectedMetric = ExpectedMetric MetricId MonthKey Money Text

instance FromJSON ExpectedMetric where
  parseJSON = withObject "ExpectedMetric" $ \o ->
    ExpectedMetric <$> o .: "metric_id" <*> o .: "measured_month" <*> o .: "value" <*> o .: "source"

data ExpectedFee = ExpectedFee TransactionId FeeId Money

instance FromJSON ExpectedFee where
  parseJSON = withObject "ExpectedFee" $ \o -> ExpectedFee <$> o .: "transaction_id" <*> o .: "fee_id" <*> o .: "amount"

data ExpectedClawback = ExpectedClawback TransactionId RuleId MonthKey Money

instance FromJSON ExpectedClawback where
  parseJSON = withObject "ExpectedClawback" $ \o -> ExpectedClawback <$> o .: "transaction_id" <*> o .: "rule_id" <*> o .: "period" <*> o .: "amount"

data Expected = Expected
  { exGross :: Maybe Money
  , exDiscounts :: Maybe Money
  , exCashback :: Maybe Money
  , exPointsEarned :: Maybe (Map PointsId Integer)
  , exPointsValue :: Maybe Money
  , exCardFees :: Maybe Money
  , exForeignFees :: Maybe Money
  , exNet :: Maybe Money
  , exRewards :: Maybe [ExpectedReward]
  , exOutcomes :: [ExpectedOutcome]
  , exPeriods :: [ExpectedPeriod]
  , exTransactionFees :: Maybe [ExpectedFee]
  , exTransactionFeeWaivers :: Maybe [ExpectedFee]
  , exClawbacks :: Maybe [ExpectedClawback]
  , exRemoved :: Maybe [TransactionId]
  }

instance FromJSON Expected where
  parseJSON = withObject "Expected" $ \o ->
    Expected
      <$> o .:? "gross_rewards"
      <*> o .:? "discounts"
      <*> o .:? "cashback"
      <*> o .:? "points_earned"
      <*> o .:? "points_value"
      <*> o .:? "card_fees"
      <*> o .:? "foreign_fees"
      <*> o .:? "net_card_value"
      <*> o .:? "rewards"
      <*> o .:? "outcomes" .!= []
      <*> o .:? "periods" .!= []
      <*> o .:? "transaction_fees"
      <*> o .:? "transaction_fee_waivers"
      <*> o .:? "clawbacks"
      <*> o .:? "removed_by_reversal"

loadGolden :: FilePath -> IO GoldenFile
loadGolden path = do
  bs <- BS.readFile path
  case eitherDecodeStrict' bs of
    Left err -> fail (path <> ": " <> err)
    Right g -> pure g

errorCode :: EvalError -> Text
errorCode e = case toJSON e of
  Object o | Just (String c) <- KM.lookup "code" o -> c
  _ -> "?"

spec :: Spec
spec = describe "golden scenarios (fixtures/golden)" $ do
  dir <- runIO (fixturePath "golden")
  files <- runIO (sort . filter (".json" `isSuffixOf`) <$> listDirectory dir)
  mapM_ (goldenFileSpec . (dir </>)) files

goldenFileSpec :: FilePath -> Spec
goldenFileSpec path = do
  g <- runIO (loadGolden path)
  describe (T.unpack (gfId g) <> " — " <> T.unpack (gfTitle g)) $
    case (gfCard g, gfScenario g) of
      (Just cardPath, _) -> ledgerGolden g cardPath
      (Nothing, Just scenarioPath) -> scenarioGolden g scenarioPath
      (Nothing, Nothing) -> it "names a card or a scenario" $ expectationFailure "golden file needs card or scenario"

ledgerGolden :: GoldenFile -> FilePath -> Spec
ledgerGolden g cardPath = do
  card <- runIO (loadSurfaceFixture cardPath)
  let compiled = compile (CompileOptions (gfAssumptions g)) card
  it "compiles the card fixture" $
    either (expectationFailure . show) (const (pure ())) compiled
  case compiled of
    Left _ -> pure ()
    Right program -> do
      it "has the expected verification status" $
        case gfExpectedStatus g of
          Nothing -> pure ()
          Just st -> cpStatus program `shouldBe` st
      mapM_ (goldenCaseSpec program) (gfCases g)

scenarioGolden :: GoldenFile -> FilePath -> Spec
scenarioGolden g scenarioPath = do
  scenario <- runIO $ do
    bs <- fixturePath scenarioPath >>= BS.readFile
    either (fail . show) pure (Yaml.decodeEither' bs)
  cards <- runIO (mapM loadSurfaceFixture (gfCards g))
  let programs = traverse (compile defaultCompileOptions) cards
  it "compiles every card fixture" $ either (expectationFailure . show) (const (pure ())) programs
  case programs of
    Left _ -> pure ()
    Right ps -> mapM_ (scenarioCaseSpec scenario ps) (gfScenarioCases g)

scenarioCaseSpec :: Scenario -> [CoreProgram] -> ScenarioCase -> Spec
scenarioCaseSpec scenario0 programs sc = describe ("case " <> T.unpack (scId sc)) $ do
  let scenario = maybe scenario0 (\m -> scenario0{snFeeMode = m}) (scFeeMode sc)
      overrides = Map.fromList [(dcDemand c, c) | c <- scPlanOverrides sc]
      plan = Plan [Map.findWithDefault c (dcDemand c) overrides | c <- planChoices (baselinePlan scenario)]
      result = do
        ledger <- either (Left . show) Right (generateLedger scenario plan)
        either (Left . show) Right (compareCards (ComparisonEnvironment (scenarioEnvironment scenario) CompareVerifiedOnly) programs ledger)
  case (scExpected sc, result) of
    (Nothing, _) -> pure ()
    (Just _, Left err) -> it "compares" $ expectationFailure err
    (Just ex, Right r) -> do
      mapM_ (\w -> it "winner" $ crWinner r `shouldBe` Just w) (ecmWinner ex)
      mapM_ (\a -> it "advantage" $ crAdvantage r `shouldBe` Just a) (ecmAdvantage ex)
      mapM_ (\m -> it "months" $ crMonths r `shouldBe` m) (ecmMonths ex)
      it "orders cards by net value" $ map cmpCardId (crCards r) `shouldBe` map ecCard (ecmCards ex)
      mapM_ (cardExpectation r) (ecmCards ex)
  case (scOptimize sc, scExpectedOptimization sc) of
    (True, Just ex) -> case optimize defaultOptimizationEnvironment programs scenario of
      Left err -> it "optimizes" $ expectationFailure (show err)
      Right o -> do
        it "never returns a plan worse than the baseline (dominance)" $
          moneyMinorUnits (poNetValue (orBest o)) `shouldSatisfy` (>= moneyMinorUnits (poNetValue (orBaseline o)))
        it "preserves required demand" $ do
          orDemandConserved o `shouldBe` True
          poConserved (orBaseline o) `shouldBe` True
        mapM_ (\v -> it "improvement" $ orImprovement o `shouldBe` v) (eoImprovement ex)
        mapM_ (\v -> it "improvement per month" $ orImprovementPerMonth o `shouldBe` v) (eoImprovementPerMonth ex)
        mapM_ (\v -> it "plans evaluated" $ orPlansEvaluated o `shouldBe` v) (eoPlansEvaluated ex)
        mapM_ (\v -> it "demand conserved flag" $ orDemandConserved o `shouldBe` v) (eoConserved ex)
        mapM_ (\v -> it "baseline net" $ poNetValue (orBaseline o) `shouldBe` v) (eoBaselineNet ex)
        mapM_ (\v -> it "best net" $ poNetValue (orBest o) `shouldBe` v) (eoBestNet ex)
        mapM_ (\c -> it ("best plan choice for " <> T.unpack (dcDemand c)) $ [x | x <- planChoices (poPlan (orBest o)), dcDemand x == dcDemand c] `shouldBe` [c]) (eoBestChoices ex)
        mapM_ (\ks -> it "strategy kinds" $ map ssKind (orStrategy o) `shouldBe` ks) (eoStrategyKinds ex)
        mapM_ (\ts -> it "demand totals" $ Map.filterWithKey (\k _ -> Map.member k ts) (poDemandTotals (orBest o)) `shouldBe` ts) (eoDemandTotals ex)
        mapM_ (\d -> it ("never spends optional demand " <> T.unpack d) $ Map.member d (poDemandTotals (orBest o)) `shouldBe` False) (eoAbsentDemands ex)
    _ -> pure ()
  where
    cardExpectation r ec = describe (T.unpack (unCardId (ecCard ec))) $ do
      let found = [c | c <- crCards r, cmpCardId c == ecCard ec]
      case found of
        [c] -> do
          mapM_ (\v -> it "gross rewards" $ cmpGrossRewards c `shouldBe` v) (ecGross ec)
          mapM_ (\v -> it "card fees" $ cmpCardFees c `shouldBe` v) (ecCardFees ec)
          mapM_ (\v -> it "foreign fees" $ cmpForeignFees c `shouldBe` v) (ecForeignFees ec)
          mapM_ (\v -> it "net value" $ cmpNetValue c `shouldBe` v) (ecNet ec)
          mapM_ (\v -> it "gross rewards every month" $ map psGrossRewards (evPeriods (cmpEvaluation c)) `shouldSatisfy` all (== v)) (ecMonthlyGross ec)
        _ -> it "is present exactly once" $ expectationFailure "card missing"

goldenCaseSpec :: CoreProgram -> GoldenCase -> Spec
goldenCaseSpec program gc = describe ("case " <> T.unpack (gcId gc)) $ do
  let result = evaluate (gcEnvironment gc) program (gcLedger gc)
  case (gcExpectedError gc, result) of
    (Just code, Left err) -> it ("fails with " <> T.unpack code) $ errorCode err `shouldBe` code
    (Just code, Right _) -> it ("fails with " <> T.unpack code) $ expectationFailure "evaluation unexpectedly succeeded"
    (Nothing, Left err) -> it "evaluates" $ expectationFailure ("evaluation failed: " <> show err)
    (Nothing, Right e) -> do
      it "is deterministic (re-evaluation is byte-identical)" $
        fmap encode (evaluate (gcEnvironment gc) program (gcLedger gc)) `shouldBe` Right (encode e)
      it "keeps trace reward deltas consistent with the money rewards (per currency)" $ do
        let deltas = [m | Just m <- map traceRewardDelta (evTrace e)]
            billing = moneyCurrency (evGrossRewards e)
        sum [moneyMinorUnits m | m <- deltas, moneyCurrency m == billing] `shouldBe` moneyMinorUnits (evDiscounts e) + moneyMinorUnits (evCashback e)
        Map.fromListWith (+) [(pid, moneyMinorUnits m) | m <- deltas, Points pid <- [moneyCurrency m]] `shouldBe` Map.filter (/= 0) (evPointsEarned e)
      it "G12: every rule that contributed money has provenance" $ do
        let paidRules = [r | (_, r, m) <- rewarded e, moneyMinorUnits m > 0]
        mapM_ (\r -> maybe (expectationFailure ("unknown rule " <> show r)) (\rule -> brProvenance rule `shouldNotBe` []) (lookupRule r program)) paidRules
      mapM_ (expectations e) (gcExpected gc)
  where
    rewarded e = [(rtTransaction rt, rtRule rt, rdFinalReward d) | RuleEvaluated rt <- evTrace e, Rewarded d <- [rtOutcome rt]]
    detailFor e t r = case [d | RuleEvaluated rt <- evTrace e, rtTransaction rt == t, rtRule rt == r, Rewarded d <- [rtOutcome rt]] of
      (d : _) -> Just d
      [] -> Nothing
    outcomeOf e t r = case [rtOutcome rt | RuleEvaluated rt <- evTrace e, rtTransaction rt == t, rtRule rt == r] of
      (o : _) -> Just o
      [] -> Nothing

    expectations e ex = do
      let check name f expected = case expected of
            Nothing -> pure ()
            Just v -> it name $ f e `shouldBe` v
      check "gross rewards" evGrossRewards (exGross ex)
      check "discounts" evDiscounts (exDiscounts ex)
      check "cashback" evCashback (exCashback ex)
      check "points earned" evPointsEarned (exPointsEarned ex)
      check "points value" evPointsValue (exPointsValue ex)
      check "card fees" evCardFees (exCardFees ex)
      check "foreign fees" evForeignFees (exForeignFees ex)
      check "net card value" evNetCardValue (exNet ex)
      case exRewards ex of
        Nothing -> pure ()
        Just ers -> do
          it "rewards exactly the expected transactions, in order" $
            rewarded e `shouldBe` [(erTransaction r, erRule r, erAmount r) | r <- ers]
          mapM_ (rewardDetail e) ers
      mapM_ (outcome e) (exOutcomes ex)
      mapM_ (period e) (exPeriods ex)
      case exTransactionFees ex of
        Nothing -> pure ()
        Just fees ->
          it "charges the expected transaction fees" $
            [(t, f, m) | TransactionFeeCharged t f _ m <- evTrace e] `shouldBe` [(t, f, m) | ExpectedFee t f m <- fees]
      case exTransactionFeeWaivers ex of
        Nothing -> pure ()
        Just fees ->
          it "waives the expected transaction fees" $
            [(t, f, m) | TransactionFeeWaived t f _ m _ _ _ <- evTrace e] `shouldBe` [(t, f, m) | ExpectedFee t f m <- fees]
      case exClawbacks ex of
        Nothing -> pure ()
        Just cbs ->
          it "books the expected clawbacks" $
            [(t, r, m, amt) | Clawback t _ m r amt <- evTrace e] `shouldBe` [(t, r, m, amt) | ExpectedClawback t r m amt <- cbs]
      case exRemoved ex of
        Nothing -> pure ()
        Just ts ->
          it "removes the expected reversed transactions" $
            [t | TransactionRemovedByReversal t _ _ _ <- evTrace e] `shouldBe` ts

    rewardDetail e er = it ("reward detail for " <> show (erTransaction er) <> "/" <> show (erRule er)) $
      case detailFor e (erTransaction er) (erRule er) of
        Nothing -> expectationFailure "not rewarded"
        Just d -> do
          mapM_ (\pos -> fmap stPosition (rdSelection d) `shouldBe` Just pos) (erPosition er)
          mapM_ (\raw -> rdRawReward d `shouldBe` raw) (erRaw er)
          mapM_ (\pb -> rdPoolRemainingBefore d `shouldBe` Just pb) (erPoolBefore er)

    outcome e eo = it ("outcome for " <> show (eoTransaction eo) <> "/" <> show (eoRule eo) <> " is " <> T.unpack (eoReason eo)) $
      case outcomeOf e (eoTransaction eo) (eoRule eo) of
        Nothing -> expectationFailure "no trace for this transaction/rule"
        Just o -> do
          outcomeReason o `shouldBe` Just (eoReason eo)
          case o of
            CountExhausted s -> do
              mapM_ (\p -> stPosition s `shouldBe` p) (eoPosition eo)
              mapM_ (\l -> stLimit s `shouldBe` l) (eoLimit eo)
            _ -> pure ()

    period e ep = describe ("period " <> show (epPeriod ep)) $ do
      let found = [p | p <- evPeriods e, psPeriod p == epPeriod ep]
      it "exists" $ length found `shouldBe` 1
      case found of
        [p] -> do
          mapM_ (\g -> it "gross rewards" $ psGrossRewards p `shouldBe` g) (epGross ep)
          mapM_ (\rt -> it "rule totals" $ psRuleTotals p `shouldBe` rt) (epRuleTotals ep)
          mapM_ (\pools -> it "pool usage" $ psPools p `shouldBe` pools) (epPools ep)
          mapM_ (\ms -> it "metrics" $ metricsOf p `shouldBe` [(m, mo, v, s) | ExpectedMetric m mo v s <- ms]) (epMetrics ep)
        _ -> pure ()
      where
        metricsOf p =
          [ (mtMetric mt, mtMeasuredMonth mt, mtValue mt, srcText (mtSource mt))
          | PeriodOpened m mts _ <- evTrace e
          , m == psPeriod p
          , mt <- mts
          ]
        srcText FromLedger = "from_ledger"
        srcText FromEnvironment = "from_environment"
