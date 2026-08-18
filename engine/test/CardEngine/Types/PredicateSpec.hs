module CardEngine.Types.PredicateSpec (spec) where

import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (decode, eitherDecode, encode)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Time (DayOfWeek (..))
import Test.Hspec

tx :: Transaction
tx =
  Transaction
    { txId = TransactionId "tx-1"
    , txOccurredAt = either (error . show) id (parseInstant "2025-03-05T10:00:00+09:00")
    , txPostedAt = Nothing
    , txSettledAt = Nothing
    , txMerchant = Merchant (MerchantId "coupang") Nothing
    , txCategory = Just (MerchantCategory "online_shopping")
    , txOriginalAmount = krw 60000
    , txBilledAmount = krw 60000
    , txChannel = DirectCard
    , txGeography = Domestic
    , txAttributes = Set.fromList [TransactionAttribute "recurring"]
    }

groups :: PredicateEnv
groups = PredicateEnv (MerchantGroups (Map.fromList [(MerchantGroupId "malls", Set.fromList [MerchantId "coupang", MerchantId "ssg"])])) kstOffset

spec :: Spec
spec = describe "CardEngine.Types.Predicate" $ do
  describe "evaluation" $ do
    it "matches merchant groups from data, not code" $ do
      evalPredicate groups (MerchantIn (MerchantGroupId "malls")) tx `shouldBe` Right True
      evalPredicate groups (MerchantIn (MerchantGroupId "unknown")) tx `shouldBe` Left (UnknownMerchantGroup (MerchantGroupId "unknown"))
    it "composes with all_of / any_of / not" $ do
      let p = AllOf [MerchantIn (MerchantGroupId "malls"), ChannelIs DirectCard, Not (CategoryIs (MerchantCategory "taxes"))]
      evalPredicate groups p tx `shouldBe` Right True
      evalPredicate groups (AnyOf [GeographyIs Overseas, HasAttribute (TransactionAttribute "recurring")]) tx `shouldBe` Right True
      evalPredicate groups (Not (AllOf [])) tx `shouldBe` Right False
    it "compares amounts against the billed amount" $ do
      evalPredicate groups (AmountAtLeast (krw 60000)) tx `shouldBe` Right True
      evalPredicate groups (AmountAtLeast (krw 60001)) tx `shouldBe` Right False
    it "never silently compares across currencies" $
      evalPredicate groups (AmountAtLeast (usdCents 1)) tx `shouldBe` Left (PredicateCurrencyMismatch (CurrencyMismatch KRW USD))
    it "does not treat unknown geography as domestic" $
      evalPredicate groups (GeographyIs Domestic) tx{txGeography = UnknownGeography} `shouldBe` Right False
    it "tests time of day in the issuer's zone, with overnight ranges" $ do
      -- tx is 10:00 KST
      let night = TimeOfDayIn (TimeRange (21 * 60) (9 * 60))
          day = TimeOfDayIn (TimeRange (9 * 60) (21 * 60))
      evalPredicate groups night tx `shouldBe` Right False
      evalPredicate groups day tx `shouldBe` Right True
      let late = tx{txOccurredAt = either (error . show) id (parseInstant "2025-03-05T22:30:00+09:00")}
          earlyMorning = tx{txOccurredAt = either (error . show) id (parseInstant "2025-03-05T08:59:00+09:00")}
          nineSharp = tx{txOccurredAt = either (error . show) id (parseInstant "2025-03-05T09:00:00+09:00")}
      evalPredicate groups night late `shouldBe` Right True
      evalPredicate groups night earlyMorning `shouldBe` Right True
      evalPredicate groups night nineSharp `shouldBe` Right False -- [21:00, 09:00): 09:00 is out
    it "tests the local weekday" $ do
      -- 2025-03-05 is a Wednesday; 2025-03-08 a Saturday. Saturday 23:30 KST is Saturday 14:30Z.
      let weekend = DayOfWeekIn [Weekday Saturday, Weekday Sunday]
      evalPredicate groups weekend tx `shouldBe` Right False
      evalPredicate groups weekend tx{txOccurredAt = either (error . show) id (parseInstant "2025-03-08T14:30:00Z")} `shouldBe` Right True
      -- the same instant is Sunday in UTC+10 but Saturday in KST: zone matters
      evalPredicate groups{peZone = TimeZoneOffset 600} weekend tx{txOccurredAt = either (error . show) id (parseInstant "2025-03-08T14:30:00Z")} `shouldBe` Right True
      evalPredicate groups (DayOfWeekIn [Weekday Wednesday]) tx `shouldBe` Right True

  describe "JSON" $ do
    it "parses the single-key object syntax" $ do
      eitherDecode "{\"all_of\":[{\"merchant_group\":\"malls\"},{\"not\":{\"category\":\"taxes\"}}]}"
        `shouldBe` Right (AllOf [MerchantIn (MerchantGroupId "malls"), Not (CategoryIs (MerchantCategory "taxes"))])
    it "rejects multi-key and unknown predicates" $ do
      (decode "{\"merchant\":\"a\",\"category\":\"b\"}" :: Maybe TxPredicate) `shouldBe` Nothing
      (decode "{\"formula\":\"amount * 0.05\"}" :: Maybe TxPredicate) `shouldBe` Nothing
    it "round-trips" $ do
      let p = AnyOf [AmountAtLeast (krw 10000), ChannelIs (OtherChannel "toss_pay"), GeographyIs Overseas, TimeOfDayIn (TimeRange (21 * 60) (9 * 60)), DayOfWeekIn [Weekday Saturday, Weekday Sunday]]
      decode (encode p) `shouldBe` Just p
    it "parses time_of_day and day_of_week" $ do
      eitherDecode "{\"time_of_day\":{\"from\":\"21:00\",\"to\":\"09:00\"}}" `shouldBe` Right (TimeOfDayIn (TimeRange 1260 540))
      eitherDecode "{\"day_of_week\":[\"saturday\",\"sunday\"]}" `shouldBe` Right (DayOfWeekIn [Weekday Saturday, Weekday Sunday])
      (decode "{\"time_of_day\":{\"from\":\"25:00\",\"to\":\"09:00\"}}" :: Maybe TxPredicate) `shouldBe` Nothing
