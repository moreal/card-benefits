module CardEngine.Surface.ParseSpec (spec) where

import CardEngine.Compile.Error
import CardEngine.Surface.Json (Resolved (..), UnresolvedReason (..))
import CardEngine.Surface.Parse
import CardEngine.Surface.Types
import CardEngine.Surface.Validate
import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate
import CardEngine.Types.Time
import CardEngine.Types.Transaction (PaymentChannel (..))
import Data.Aeson (Value, decode, encode, toJSON)
import Data.ByteString.Char8 qualified as BS8
import Data.Maybe (listToMaybe)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Test.Hspec
import TestUtil

yaml :: [String] -> Either CompileError SurfaceCard
yaml = parseSurfaceYaml . BS8.pack . unlines

isParseError :: Either CompileError a -> Bool
isParseError = \case
  Left (CompileError _ (SurfaceParseError _)) -> True
  _ -> False

parseErrorMessage :: Either CompileError a -> String
parseErrorMessage = \case
  Left (CompileError _ (SurfaceParseError t)) -> T.unpack t
  _ -> ""

minimalHeader :: [String]
minimalHeader =
  [ "dsl_version: 1"
  , "card:"
  , "  id: t"
  , "  display_name: T"
  ]

spec :: Spec
spec = describe "CardEngine.Surface.Parse" $ do
  describe "fixture" $ do
    it "parses the example YAML card and round-trips through JSON" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      cmId (scCard card) `shouldBe` CardId "example-online"
      cmTimezone (scCard card) `shouldBe` kstOffset
      map sbId (scBenefits card) `shouldBe` [RuleId "online-shopping", RuleId "membership"]
      let Just online = lookup (RuleId "online-shopping") [(sbId b, b) | b <- scBenefits card]
      sbReward online `shouldBe` Resolved (RewardPercentageOff (Rate (1 / 20)))
      sbWhen online `shouldBe` AllOf [MerchantIn (MerchantGroupId "major-online-malls"), ChannelIs DirectCard]
      (slEligibleTransactions <$> sbLimits online) `shouldBe` Just [SurfaceCountLimit CalendarMonth (Resolved (CountFixed 2)) (Just (Resolved Chronological))]
      -- JSON round trip preserves the AST
      (decode (encode card) :: Maybe Value) `shouldSatisfy` maybe False (const True)
      parseSurfaceValue (toJSON card) `shouldBe` Right card
    it "passes structural and reference validation with no unresolved values" $ do
      card <- loadSurfaceFixture "cards/examples/minimal-online-shopping.yaml"
      validateSurface card `shouldBe` []
      collectUnresolved card `shouldBe` []

  describe "structural strictness" $ do
    it "rejects unknown top-level keys" $ do
      let r = yaml (minimalHeader <> ["formula: \"amount * 0.05\""])
      r `shouldSatisfy` isParseError
      parseErrorMessage r `shouldContain` "unknown key(s) \"formula\""
    it "rejects unknown nested keys" $ do
      let r = yaml (minimalHeader <> ["benefits:", "  - id: b", "    when: {merchant: x}", "    reward: {percentage_off: 0.1}", "    bonus: true"])
      r `shouldSatisfy` isParseError
      parseErrorMessage r `shouldContain` "bonus"
    it "rejects rewards with several kinds" $ do
      let r = yaml (minimalHeader <> ["benefits:", "  - id: b", "    when: {merchant: x}", "    reward: {percentage_off: 0.1, fixed_discount: {KRW: 100}}"])
      parseErrorMessage r `shouldContain` "exactly one kind"
    it "rejects capacity with both fixed and tiered" $ do
      let r = yaml (minimalHeader <> ["benefit_pools:", "  - id: p", "    period: calendar_month", "    capacity: {fixed: {KRW: 1}, tiered: {metric: m, tiers: []}}"])
      parseErrorMessage r `shouldContain` "exactly one of"
    it "rejects invalid JSON" $
      parseSurfaceJson "{" `shouldSatisfy` isParseError

  describe "unresolved values" $ do
    it "represents an unresolved selection policy without guessing" $ do
      let Right card =
            yaml
              ( minimalHeader
                  <> [ "benefits:"
                     , "  - id: b"
                     , "    when: {merchant: x}"
                     , "    reward: {percentage_off: 0.05}"
                     , "    limits:"
                     , "      eligible_transactions:"
                     , "        period: calendar_month"
                     , "        max_count: 2"
                     , "        selection:"
                     , "          unresolved:"
                     , "            reason: \"source states a monthly count but not the order\""
                     , "            candidates: [chronological, highest_reward]"
                     ]
              )
          [b] = scBenefits card
      (sclSelection =<< (listToMaybe . slEligibleTransactions =<< sbLimits b))
        `shouldBe` Just (Unresolved (UnresolvedReason "source states a monthly count but not the order" ["chronological", "highest_reward"]))
      map cePath (collectUnresolved card) `shouldBe` [SpecPath ["benefits", "b", "limits", "eligible_transactions", "selection"]]
    it "represents an unresolved reward" $ do
      let Right card = yaml (minimalHeader <> ["benefits:", "  - id: b", "    when: {merchant: x}", "    reward: {unresolved: {reason: \"rate illegible\"}}"])
          [b] = scBenefits card
      sbReward b `shouldBe` Unresolved (UnresolvedReason "rate illegible" [])
    it "rejects malformed unresolved markers" $
      yaml (minimalHeader <> ["benefits:", "  - id: b", "    when: {merchant: x}", "    reward: {unresolved: {because: \"x\"}}"]) `shouldSatisfy` isParseError

  describe "validateSurface" $ do
    it "rejects unsupported DSL versions" $ do
      let Right card = yaml ["dsl_version: 2", "card: {id: t, display_name: T}"]
      map ceKind (validateSurface card) `shouldBe` [UnsupportedDslVersion 2 1]
    it "reports unknown references with paths" $ do
      let Right card =
            yaml
              ( minimalHeader
                  <> [ "benefits:"
                     , "  - id: b"
                     , "    when: {merchant_group: ghosts}"
                     , "    reward: {percentage_off: 0.05}"
                     , "    consumes_pool: nope"
                     , "    requires: {metric_at_least: {metric: m, amount: {KRW: 1}}}"
                     , "    provenance: [{source_id: src, locator: x}]"
                     ]
              )
      validateSurface card
        `shouldMatchList` [ mkError (SpecPath ["benefits", "b", "when"]) (UnknownMerchantGroupReference (MerchantGroupId "ghosts"))
                          , mkError (SpecPath ["benefits", "b", "consumes_pool"]) (UnknownPoolReference (PoolId "nope"))
                          , mkError (SpecPath ["benefits", "b", "requires", "metric_at_least", "metric"]) (UnknownSpendMetric (MetricId "m"))
                          , mkError (SpecPath ["benefits", "b", "provenance"]) (UnknownSourceReference (SourceId "src"))
                          ]
    it "reports duplicate identifiers" $ do
      let Right card = yaml (minimalHeader <> ["merchant_groups:", "  - {id: g, members: [a]}", "  - {id: g, members: [b]}"])
      validateSurface card `shouldBe` [mkError (SpecPath ["merchant_groups"]) (DuplicateIdentifier "g")]
    it "reports unknown rules in pool priority lists" $ do
      let Right card = yaml (minimalHeader <> ["benefit_pools:", "  - id: p", "    period: calendar_month", "    capacity: {fixed: {KRW: 1000}}", "    allocation: {by_rule_priority: [zzz]}"])
      validateSurface card `shouldBe` [mkError (SpecPath ["benefit_pools", "p", "allocation", "by_rule_priority"]) (UnknownRuleReference (RuleId "zzz"))]
    it "serialises errors as typed JSON, not bare strings" $ do
      let e = mkError (SpecPath ["benefits", "b", "consumes_pool"]) (UnknownPoolReference (PoolId "nope"))
      encode e `shouldBe` "{\"code\":\"unknown_pool_reference\",\"message\":\"unknown pool nope\",\"path\":\"benefits.b.consumes_pool\"}"
    it "keeps utf-8 display names intact" $ do
      let Right card = parseSurfaceYaml (encodeUtf8 (T.unlines ["dsl_version: 1", "card:", "  id: happy", "  display_name: 신한카드 국민행복"]))
      cmDisplayName (scCard card) `shouldBe` "신한카드 국민행복"
