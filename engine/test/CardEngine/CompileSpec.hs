module CardEngine.CompileSpec (spec) where

import CardEngine.Compile
import CardEngine.Compile.Error
import CardEngine.Core.Expr
import CardEngine.Core.Program
import CardEngine.Surface.Json (UnresolvedReason (..))
import CardEngine.Surface.Types (BenefitStacking (..), ReversalHandling (..), SelectionPolicy (..))
import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate (TxPredicate (..))
import CardEngine.Types.Provenance (VerificationStatus (..))
import CardEngine.Types.Time
import CardEngine.Types.Transaction (TransactionGeography (..))
import Data.Aeson (Value (..), decode, encode)
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Time (fromGregorian)
import Test.Hspec
import TestUtil

compileLines :: [Assumption] -> [String] -> Either [CompileError] CoreProgram
compileLines as = compileYaml (CompileOptions as) . BS8.pack . unlines

kinds :: Either [CompileError] a -> [CompileErrorKind]
kinds = either (map ceKind) (const [])

paths :: Either [CompileError] a -> [SpecPath]
paths = either (map cePath) (const [])

header :: [String]
header =
  [ "dsl_version: 1"
  , "card:"
  , "  id: t"
  , "  display_name: T"
  , "  date_basis: occurred_date"
  ]

benefit :: [String] -> [String]
benefit extra = ["benefits:", "  - id: b", "    when: {merchant: x}"] <> map ("    " <>) extra

spec :: Spec
spec = describe "CardEngine.Compile" $ do
  describe "example fixture" $ do
    it "compiles the example card into a normalised core program" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      case compile defaultCompileOptions card of
        Left errs -> expectationFailure (show errs)
        Right p -> do
          cpCardId p `shouldBe` CardId "example-online"
          cpDateBasis p `shouldBe` OccurredDate
          cpDateBasisExplicit p `shouldBe` True
          cpStacking p `shouldBe` ExclusiveFirstRewarded
          cpReversalPolicy p `shouldBe` ReversalPolicy (Just RestoreOriginalPeriod) Nothing
          Map.keys (cpMetrics p) `shouldBe` [MetricId "previous-month-eligible-spend"]
          let Just metric = Map.lookup (MetricId "previous-month-eligible-spend") (cpMetrics p)
          metricDomesticBasis metric `shouldBe` OccurredDate
          metricOverseasBasis metric `shouldBe` SettledDate
          metricPredicate metric `shouldBe` Not (AnyOf [CategoryIs (MerchantCategory "taxes"), CategoryIs (MerchantCategory "insurance")])
          let Just pool = Map.lookup (PoolId "integrated-discount") (cpPools p)
          bpAllocation pool `shouldBe` ByTransactionChronology
          case bpCapacity pool of
            TieredCapacity m tiers -> do
              m `shouldBe` MetricId "previous-month-eligible-spend"
              map tierValue tiers `shouldBe` [krw 10000, krw 20000, krw 40000]
            other -> expectationFailure ("expected tiered capacity, got " <> show other)
          map brId (cpRules p) `shouldBe` [RuleId "online-shopping", RuleId "membership"]
          let Just online = lookupRule (RuleId "online-shopping") p
          brReward online `shouldBe` PercentageOff (Rate (1 / 20))
          brRounding online `shouldBe` RoundDown
          brPerTransactionCap online `shouldBe` Just (krw 5000)
          brCountLimits online `shouldBe` [CountLimit CalendarMonth (FixedCount 2) Chronological]
          brPool online `shouldBe` Just (PoolId "integrated-discount")
          map ccKind (cpFees p) `shouldBe` [AnnualFee (krw 10000)]
          cpStatus p `shouldBe` Verified
          cpAssumptions p `shouldBe` []
          pvSourceSnapshotIds (cpVersion p) `shouldBe` [SourceId "example-terms"]
          T.length (pvSpecHash (cpVersion p)) `shouldBe` 64
    it "produces a stable spec hash that changes with content" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      let Right p1 = compile defaultCompileOptions card
          Right p2 = compile defaultCompileOptions card
      pvSpecHash (cpVersion p1) `shouldBe` pvSpecHash (cpVersion p2)
      let Right other = compileLines [] header
      pvSpecHash (cpVersion other) `shouldNotBe` pvSpecHash (cpVersion p1)
    it "carries the effective terms window into the program version" $ do
      let Right p = compileLines [] (header <> ["  effective_from: 2026-01-01", "  effective_until: 2026-12-31"])
          Right open = compileLines [] header
      pvEffectiveFrom (cpVersion p) `shouldBe` Just (fromGregorian 2026 1 1)
      pvEffectiveUntil (cpVersion p) `shouldBe` Just (fromGregorian 2026 12 31)
      pvEffectiveFrom (cpVersion open) `shouldBe` Nothing
      pvSpecHash (cpVersion p) `shouldNotBe` pvSpecHash (cpVersion open)
    it "serialises the core program to JSON" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      let Right p = compile defaultCompileOptions card
      (decode (encode p) :: Maybe Value) `shouldSatisfy` maybe False (const True)

  describe "tiered capacity lowering" $ do
    it "evaluates tier boundaries exactly via the typed expression language" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      let Right p = compile defaultCompileOptions card
          Just pool = Map.lookup (PoolId "integrated-discount") (cpPools p)
          metric = MetricId "previous-month-eligible-spend"
          capAt n = evalExpr (ExprEnv Nothing (Map.singleton metric (krw n))) (capacityExpr KRW (bpCapacity pool))
      capAt 0 `shouldBe` Right (krw 0)
      capAt 299999 `shouldBe` Right (krw 0)
      capAt 300000 `shouldBe` Right (krw 10000)
      capAt 599999 `shouldBe` Right (krw 10000)
      capAt 600000 `shouldBe` Right (krw 20000)
      capAt 999999 `shouldBe` Right (krw 20000)
      capAt 1000000 `shouldBe` Right (krw 40000)
      capAt 5000000 `shouldBe` Right (krw 40000)
    it "reports unknown metrics rather than defaulting" $ do
      let e = evalExpr (ExprEnv Nothing Map.empty) (capacityExpr KRW (TieredCapacity (MetricId "m") [Tier (krw 0) Nothing (krw 1)]))
      e `shouldBe` Left (ExprUnknownMetric (MetricId "m"))

  describe "semantic validation" $ do
    it "rejects money in another currency than the billing currency" $ do
      let r = compileLines [] (header <> benefit ["reward: {fixed_discount: {USD: 1}}", "limits: {per_transaction_reward: {USD: 5}}"])
      kinds r `shouldMatchList` [CurrencyMismatchError KRW USD, CurrencyMismatchError KRW USD]
      paths r `shouldMatchList` [SpecPath ["benefits", "b", "reward", "fixed_discount"], SpecPath ["benefits", "b", "limits", "per_transaction_reward"]]
    it "rejects percentages outside [0, 1]" $
      kinds (compileLines [] (header <> benefit ["reward: {percentage_off: 1.5}"])) `shouldBe` [InvalidPercentage (Rate (3 / 2))]
    it "rejects negative limits and non-positive counts" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  per_transaction_reward: {KRW: -1}"
                    , "  eligible_transactions: {period: calendar_month, max_count: 0, selection: chronological}"
                    ]
              )
      kinds r `shouldMatchList` [NegativeLimit (krw (-1)), NonPositiveCount 0]
    it "requires an explicit selection policy for count limits" $ do
      let r = compileLines [] (header <> benefit ["reward: {percentage_off: 0.05}", "limits: {eligible_transactions: {period: calendar_month, max_count: 2}}"])
      kinds r `shouldBe` [MissingSelectionPolicy]
      paths r `shouldBe` [SpecPath ["benefits", "b", "limits", "eligible_transactions", "selection"]]
    it "requires a known date basis for chronological rules" $ do
      let noBasis = ["dsl_version: 1", "card: {id: t, display_name: T}"]
          r = compileLines [] (noBasis <> benefit ["reward: {percentage_off: 0.05}", "limits: {eligible_transactions: {period: calendar_month, max_count: 2, selection: chronological}}"])
      kinds r `shouldBe` [MissingDateBasisForChronologicalRule]
    it "requires a known date basis for ranked selection policies too (decision 0021)" $ do
      let noBasis = ["dsl_version: 1", "card: {id: t, display_name: T}"]
          r = compileLines [] (noBasis <> benefit ["reward: {percentage_off: 0.05}", "limits: {eligible_transactions: {period: calendar_month, max_count: 2, selection: highest_transaction_amount}}"])
      kinds r `shouldBe` [MissingDateBasisForChronologicalRule]
    it "rejects two different ranked selection policies on one rule (decision 0021)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  eligible_transactions:"
                    , "    - {period: calendar_day, max_count: 1, selection: highest_transaction_amount}"
                    , "    - {period: calendar_month, max_count: 2, selection: highest_reward}"
                    ]
              )
      kinds r `shouldBe` [ConflictingSelectionPolicies (RuleId "b")]
    it "allows one ranked policy alongside chronological limits (decision 0021)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  eligible_transactions:"
                    , "    - {period: calendar_day, max_count: 1, selection: chronological}"
                    , "    - {period: calendar_month, max_count: 2, selection: highest_transaction_amount}"
                    ]
              )
      kinds r `shouldBe` []
    it "rejects highest_reward with period_total accrual (decision 0021)" $ do
      let r =
            compileLines
              []
              ( header
                  <> [ "  points:"
                     , "    - {id: pts, value_per_point: {KRW: 1}}"
                     ]
                  <> benefit
                    [ "reward: {points_per_unit: {points: pts, unit: {KRW: 1000}, points_per_unit: 1, accrual: period_total}}"
                    , "limits: {eligible_transactions: {period: calendar_month, max_count: 2, selection: highest_reward}}"
                    ]
              )
      kinds r `shouldBe` [HighestRewardWithPeriodTotalAccrual (RuleId "b")]
    it "rejects highest_reward with a spend cap (decision 0024)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  per_period_transaction_amount: {period: calendar_month, max: {KRW: 100000}}"
                    , "  eligible_transactions: {period: calendar_month, max_count: 2, selection: highest_reward}"
                    ]
              )
      kinds r `shouldBe` [HighestRewardWithSpendCap (RuleId "b")]
    it "rejects a by-metric rate over an undeclared metric (decision 0024)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward:"
                    , "  percentage_off_by_metric:"
                    , "    metric: ghost"
                    , "    tiers:"
                    , "      - {min_inclusive: {KRW: 0}, rate: 0.01}"
                    ]
              )
      kinds r `shouldBe` [UnknownSpendMetric (MetricId "ghost")]
      paths r `shouldBe` [SpecPath ["benefits", "b", "reward", "percentage_off_by_metric", "metric"]]
    it "validates by-metric rate tiers like capacity tiers (decision 0024)" $ do
      let r =
            compileLines
              []
              ( header
                  <> [ "spend_metrics:"
                     , "  - id: prev"
                     , "    window: previous_calendar_month"
                     , "    domestic_date_basis: occurred_date"
                     , "    overseas_date_basis: occurred_date"
                     ]
                  <> benefit
                    [ "reward:"
                    , "  percentage_off_by_metric:"
                    , "    metric: prev"
                    , "    tiers:"
                    , "      - {min_inclusive: {KRW: 0}, max_exclusive: {KRW: 300000}, rate: 0.01}"
                    , "      - {min_inclusive: {KRW: 500000}, rate: 0.02}"
                    ]
              )
      kinds r `shouldBe` [InvalidTiers TiersGap]
    it "rejects two spend caps over one period (decision 0026)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  per_period_transaction_amount:"
                    , "    - {period: calendar_month, max: {KRW: 100000}}"
                    , "    - {period: calendar_month, max: {KRW: 200000}}"
                    ]
              )
      kinds r `shouldBe` [DuplicateSpendCapPeriod "CalendarMonth"]
    it "rejects a tiered spend cap over an undeclared metric (decision 0026)" $ do
      let r =
            compileLines
              []
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  per_period_transaction_amount:"
                    , "    period: calendar_month"
                    , "    max:"
                    , "      tiered:"
                    , "        metric: ghost"
                    , "        tiers:"
                    , "          - {min_inclusive: {KRW: 0}, value: {KRW: 100000}}"
                    ]
              )
      kinds r `shouldBe` [UnknownSpendMetric (MetricId "ghost")]
    it "applies an assumption to an unresolved spend-cap max (decision 0024)" $ do
      let Just capV = decode "{\"KRW\": 100000}"
          a = Assumption (SpecPath ["benefits", "b", "limits", "per_period_transaction_amount", "max"]) capV Nothing
          r =
            compileLines
              [a]
              ( header
                  <> benefit
                    [ "reward: {percentage_off: 0.05}"
                    , "limits:"
                    , "  per_period_transaction_amount:"
                    , "    period: calendar_month"
                    , "    max:"
                    , "      unresolved:"
                    , "        reason: \"the page does not state the cap\""
                    ]
              )
      case r of
        Left errs -> expectationFailure (show errs)
        Right p -> map brSpendCaps (cpRules p) `shouldBe` [[SpendCap CalendarMonth (FixedSpendMax (krw 100000))]]
    it "does not require a date basis for rules without ordering" $ do
      let noBasis = ["dsl_version: 1", "card: {id: t, display_name: T}"]
          Right p = compileLines [] (noBasis <> benefit ["reward: {percentage_off: 0.05}"])
      cpDateBasis p `shouldBe` OccurredDate
      cpDateBasisExplicit p `shouldBe` False
    it "flags ambiguous pool allocation when several rules share a pool" $ do
      let r =
            compileLines
              []
              ( header
                  <> ["benefit_pools:", "  - {id: p, period: calendar_month, capacity: {fixed: {KRW: 10000}}}"]
                  <> ["benefits:", "  - {id: a, when: {merchant: x}, reward: {percentage_off: 0.05}, consumes_pool: p}", "  - {id: b, when: {merchant: yy}, reward: {percentage_off: 0.05}, consumes_pool: p}"]
              )
      kinds r `shouldBe` [AmbiguousPoolAllocation (PoolId "p") [RuleId "a", RuleId "b"]]
    it "accepts a single-consumer pool without an allocation policy" $ do
      let Right p =
            compileLines
              []
              ( header
                  <> ["benefit_pools:", "  - {id: p, period: calendar_month, capacity: {fixed: {KRW: 10000}}}"]
                  <> ["benefits:", "  - {id: a, when: {merchant: x}, reward: {percentage_off: 0.05}, consumes_pool: p}"]
              )
      bpAllocation <$> Map.lookup (PoolId "p") (cpPools p) `shouldBe` Just ByTransactionChronology
    it "requires priority lists to cover every consumer" $ do
      let r =
            compileLines
              []
              ( header
                  <> ["benefit_pools:", "  - {id: p, period: calendar_month, capacity: {fixed: {KRW: 10000}}, allocation: {by_rule_priority: [a]}}"]
                  <> ["benefits:", "  - {id: a, when: {merchant: x}, reward: {percentage_off: 0.05}, consumes_pool: p}", "  - {id: b, when: {merchant: yy}, reward: {percentage_off: 0.05}, consumes_pool: p}"]
              )
      kinds r `shouldBe` [AmbiguousPoolAllocation (PoolId "p") [RuleId "b"]]
    it "validates tier structure" $ do
      let tiered ts = header <> ["spend_metrics:", "  - {id: m, window: previous_calendar_month, date_basis: occurred_date}", "benefit_pools:", "  - id: p", "    period: calendar_month", "    capacity:", "      tiered:", "        metric: m", "        tiers:" <> (if null ts then " []" else "")] <> map ("          - " <>) ts
      kinds (compileLines [] (tiered [])) `shouldBe` [InvalidTiers TiersEmpty]
      kinds (compileLines [] (tiered ["{min_inclusive: {KRW: 0}, max_exclusive: {KRW: 100}, value: {KRW: 1}}"])) `shouldBe` [InvalidTiers TiersNotOpenEnded]
      kinds (compileLines [] (tiered ["{min_inclusive: {KRW: 0}, max_exclusive: {KRW: 100}, value: {KRW: 1}}", "{min_inclusive: {KRW: 200}, value: {KRW: 2}}"])) `shouldBe` [InvalidTiers TiersGap]
      kinds (compileLines [] (tiered ["{min_inclusive: {KRW: 0}, max_exclusive: {KRW: 100}, value: {KRW: 1}}", "{min_inclusive: {KRW: 50}, value: {KRW: 2}}"])) `shouldBe` [InvalidTiers TiersOverlap]
      kinds (compileLines [] (tiered ["{min_inclusive: {KRW: 0}, value: {KRW: -1}}"])) `shouldBe` [InvalidTiers TierNegativeValue]
      kinds (compileLines [] (tiered ["{min_inclusive: {KRW: 0}, max_exclusive: {USD: 1}, value: {KRW: 1}}", "{min_inclusive: {KRW: 100}, value: {KRW: 1}}"])) `shouldSatisfy` any (== CurrencyMismatchError KRW USD)
    it "requires spend metrics to state their date basis unambiguously" $ do
      kinds (compileLines [] (header <> ["spend_metrics:", "  - {id: m, window: previous_calendar_month}"])) `shouldBe` [MissingMetricDateBasis]
      kinds (compileLines [] (header <> ["spend_metrics:", "  - {id: m, window: previous_calendar_month, domestic_date_basis: occurred_date}"])) `shouldBe` [MissingMetricDateBasis]
      kinds (compileLines [] (header <> ["spend_metrics:", "  - {id: m, window: previous_calendar_month, date_basis: occurred_date, domestic_date_basis: occurred_date, overseas_date_basis: settled_date}"])) `shouldBe` [ConflictingMetricDateBasis]
    it "validates exclusive_with references, self-references and stacking mode" $ do
      let cardWith stacking extra =
            [ "dsl_version: 1"
            , "card: {id: t, display_name: T, date_basis: occurred_date, benefit_stacking: " <> stacking <> "}"
            , "benefits:"
            , "  - {id: a, when: {merchant: x}, reward: {percentage_off: 0.05}" <> extra <> "}"
            , "  - {id: b, when: {merchant: yy}, reward: {percentage_off: 0.05}}"
            ]
      kinds (compileLines [] (cardWith "stackable" ", exclusive_with: [nope]")) `shouldBe` [UnknownRuleReference (RuleId "nope")]
      kinds (compileLines [] (cardWith "stackable" ", exclusive_with: [a]")) `shouldBe` [ExclusiveWithSelf (RuleId "a")]
      kinds (compileLines [] (cardWith "exclusive_first_rewarded" ", exclusive_with: [b]")) `shouldBe` [ExclusiveWithoutStackable (RuleId "a")]
      let Right p = compileLines [] (cardWith "stackable" ", exclusive_with: [b]")
      map brExclusiveWith (cpRules p) `shouldBe` [[RuleId "b"], [RuleId "a"]]
    it "restricts waived_when to rate-based fees with known metrics" $ do
      let metric = ["spend_metrics:", "  - {id: m, window: previous_calendar_month, date_basis: occurred_date}"]
          waiver = "waived_when: {metric_at_least: {metric: m, amount: {KRW: 400000}}}"
      kinds (compileLines [] (header <> metric <> ["fees:", "  - {id: f, kind: annual_fee, amount: {KRW: 1}, " <> waiver <> "}"])) `shouldBe` [FeeWaiverNotApplicable]
      kinds (compileLines [] (header <> ["fees:", "  - {id: f, kind: foreign_brand_fee, rate: 0.01, " <> waiver <> "}"])) `shouldBe` [UnknownSpendMetric (MetricId "m")]
      let Right p = compileLines [] (header <> metric <> ["fees:", "  - {id: f, kind: foreign_brand_fee, rate: 0.01, " <> waiver <> "}"])
      map ccWaivedWhen (cpFees p) `shouldBe` [Just (MetricAtLeast (MetricId "m") (krw 400000))]
    it "validates fee shapes" $ do
      kinds (compileLines [] (header <> ["fees:", "  - {id: f, kind: annual_fee}"])) `shouldBe` [MissingFeeValue]
      kinds (compileLines [] (header <> ["fees:", "  - {id: f, kind: annual_fee, amount: {KRW: 1}, rate: 0.1}"])) `shouldBe` [ConflictingFeeValue]
      kinds (compileLines [] (header <> ["fees:", "  - {id: f, kind: foreign_brand_fee, amount: {KRW: 1}}"])) `shouldBe` [MissingFeeValue]
      let Right p = compileLines [] (header <> ["fees:", "  - {id: f, kind: foreign_brand_fee, rate: 0.01}"])
      map ccKind (cpFees p) `shouldBe` [ForeignBrandFee (Rate (1 / 100)) (GeographyIs Overseas)]
    it "accumulates several independent errors in one pass" $ do
      let r = compileLines [] (header <> benefit ["reward: {percentage_off: 2}", "limits: {per_transaction_reward: {KRW: -5}}"])
      length (kinds r) `shouldBe` 2

  describe "unresolved values and assumptions" $ do
    let unresolvedSpec =
          header
            <> benefit
              [ "reward: {percentage_off: 0.05}"
              , "limits:"
              , "  eligible_transactions:"
              , "    period: calendar_month"
              , "    max_count: 2"
              , "    selection: {unresolved: {reason: \"order not stated\", candidates: [chronological]}}"
              ]
        selPath = SpecPath ["benefits", "b", "limits", "eligible_transactions", "selection"]
    it "refuses to compile unresolved material semantics" $ do
      let r = compileLines [] unresolvedSpec
      kinds r `shouldBe` [UnresolvedSourceValue (UnresolvedReason "order not stated" ["chronological"])]
      paths r `shouldBe` [selPath]
    it "compiles with an explicit assumption and records it" $ do
      let Right p = compileLines [Assumption selPath (String "chronological") (Just "assume issuer applies in transaction order")] unresolvedSpec
      cpStatus p `shouldBe` AssumptionBased
      map aaPath (cpAssumptions p) `shouldBe` [selPath]
      (brCountLimits <$> lookupRule (RuleId "b") p) `shouldBe` Just [CountLimit CalendarMonth (FixedCount 2) Chronological]
    it "rejects assumptions that point at resolved values" $ do
      let r = compileLines [Assumption (SpecPath ["benefits", "b", "reward"]) (String "x") Nothing] (header <> benefit ["reward: {percentage_off: 0.05}"])
      kinds r `shouldBe` [AssumptionDoesNotApply "no unresolved value at this path"]
    it "rejects assumptions whose value does not fit the field" $ do
      let r = compileLines [Assumption selPath (String "random") Nothing] unresolvedSpec
      case kinds r of
        [AssumptionDoesNotApply _] -> pure ()
        other -> expectationFailure (show other)
    it "parses assumptions from JSON with dotted paths" $
      fmap asPath (decode "{\"path\":\"benefits.b.reward\",\"value\":{\"percentage_off\":0.1}}")
        `shouldBe` Just (SpecPath ["benefits", "b", "reward"])

  describe "verification status" $ do
    it "is unverified when a material rule lacks verified provenance" $ do
      let Right p = compileLines [] (header <> benefit ["reward: {percentage_off: 0.05}"])
      cpStatus p `shouldBe` UnverifiedProvenance
    it "is unverified when the source has no snapshot hash" $ do
      let Right p =
            compileLines
              []
              ( header
                  <> ["sources:", "  - {id: s, url: \"https://example.invalid\"}"]
                  <> benefit ["reward: {percentage_off: 0.05}", "provenance: [{source_id: s, locator: x, status: verified}]"]
              )
      cpStatus p `shouldBe` UnverifiedProvenance
    it "keeps utf-8 content through yaml → core" $ do
      let Right p = compileYaml defaultCompileOptions (encodeUtf8 (T.unlines ["dsl_version: 1", "card:", "  id: happy", "  display_name: 신한카드 국민행복"]))
      cpDisplayName p `shouldBe` "신한카드 국민행복"
