module CardEngine.Types.PredicateSpec (spec) where

import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (decode, eitherDecode, encode)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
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

groups :: MerchantGroups
groups = MerchantGroups (Map.fromList [(MerchantGroupId "malls", Set.fromList [MerchantId "coupang", MerchantId "ssg"])])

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

  describe "JSON" $ do
    it "parses the single-key object syntax" $ do
      eitherDecode "{\"all_of\":[{\"merchant_group\":\"malls\"},{\"not\":{\"category\":\"taxes\"}}]}"
        `shouldBe` Right (AllOf [MerchantIn (MerchantGroupId "malls"), Not (CategoryIs (MerchantCategory "taxes"))])
    it "rejects multi-key and unknown predicates" $ do
      (decode "{\"merchant\":\"a\",\"category\":\"b\"}" :: Maybe TxPredicate) `shouldBe` Nothing
      (decode "{\"formula\":\"amount * 0.05\"}" :: Maybe TxPredicate) `shouldBe` Nothing
    it "round-trips" $ do
      let p = AnyOf [AmountAtLeast (krw 10000), ChannelIs (OtherChannel "toss_pay"), GeographyIs Overseas]
      decode (encode p) `shouldBe` Just p
