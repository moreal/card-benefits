module CardEngine.Types.TransactionSpec (spec) where

import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (decode, eitherDecode, encode)
import Data.Set qualified as Set
import Test.Hspec
import Test.Hspec.QuickCheck (prop)

mkTx :: String -> String -> Maybe String -> Transaction
mkTx ident occurred posted =
  Transaction
    { txId = TransactionId (toText ident)
    , txOccurredAt = inst occurred
    , txPostedAt = inst <$> posted
    , txSettledAt = Nothing
    , txMerchant = Merchant (MerchantId "coupang") Nothing
    , txCategory = Nothing
    , txOriginalAmount = krw 1000
    , txBilledAmount = krw 1000
    , txChannel = DirectCard
    , txGeography = Domestic
    , txAttributes = Set.empty
    }
  where
    toText = read . show
    inst s = either (error . show) id (parseInstant (toText s))

spec :: Spec
spec = describe "CardEngine.Types.Transaction" $ do
  describe "ordering" $ do
    it "orders by the requested date basis" $ do
      let a = mkTx "a" "2025-03-02T10:00:00+09:00" (Just "2025-03-05T00:00:00+09:00")
          b = mkTx "b" "2025-03-03T10:00:00+09:00" (Just "2025-03-04T00:00:00+09:00")
      fmap (map txId) (sortTransactions OccurredDate [b, a]) `shouldBe` Right [TransactionId "a", TransactionId "b"]
      fmap (map txId) (sortTransactions PostedDate [b, a]) `shouldBe` Right [TransactionId "b", TransactionId "a"]
    it "breaks equal instants by transaction id" $ do
      let a = mkTx "tx-2" "2025-03-02T10:00:00+09:00" Nothing
          b = mkTx "tx-1" "2025-03-02T10:00:00+09:00" Nothing
      fmap (map txId) (sortTransactions OccurredDate [a, b]) `shouldBe` Right [TransactionId "tx-1", TransactionId "tx-2"]
    it "refuses to order by a missing date instead of guessing" $ do
      let a = mkTx "a" "2025-03-02T10:00:00+09:00" Nothing
      sortTransactions PostedDate [a] `shouldBe` Left (MissingDate (TransactionId "a") PostedDate)
    prop "sorting is deterministic under permutation" $ \(perm :: [Int]) ->
      let txs = [mkTx ("t" <> show i) "2025-03-02T10:00:00+09:00" Nothing | i <- take 6 (map (`mod` 10) perm)]
          sorted = sortTransactions OccurredDate txs
       in sorted `shouldBe` sortTransactions OccurredDate (reverse txs)

  describe "JSON" $ do
    it "decodes the documented ledger transaction shape" $ do
      let raw =
            "{\"id\":\"tx-1\",\"occurred_at\":\"2025-03-05T10:00:00+09:00\",\"merchant\":\"coupang\",\
            \\"category\":\"online_shopping\",\"billed_amount\":{\"KRW\":60000},\"channel\":\"direct_card\",\
            \\"geography\":\"domestic\",\"attributes\":[\"recurring\"]}"
      case eitherDecode raw of
        Left err -> expectationFailure err
        Right t -> do
          txId t `shouldBe` TransactionId "tx-1"
          txOriginalAmount t `shouldBe` krw 60000
          txCategory t `shouldBe` Just (MerchantCategory "online_shopping")
          txAttributes t `shouldBe` Set.fromList [TransactionAttribute "recurring"]
    it "round-trips" $ do
      let t = (mkTx "a" "2025-03-02T10:00:00+09:00" (Just "2025-03-05T00:00:00+09:00")){txGeography = Overseas, txChannel = OtherChannel "paypal", txOriginalAmount = usdCents 2000}
      decode (encode t) `shouldBe` Just t
    it "keeps unknown channels as data" $
      decode "\"toss_pay\"" `shouldBe` Just (OtherChannel "toss_pay")
