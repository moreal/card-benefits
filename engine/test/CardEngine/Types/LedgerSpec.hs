module CardEngine.Types.LedgerSpec (spec) where

import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (eitherDecode)
import Data.Set qualified as Set
import Test.Hspec

inst :: String -> Instant
inst s = either (error . show) id (parseInstant (read (show s)))

purchase :: String -> String -> LedgerEvent
purchase ident when =
  PurchasePosted
    Transaction
      { txId = TransactionId (read (show ident))
      , txOccurredAt = inst when
      , txPostedAt = Nothing
      , txSettledAt = Nothing
      , txMerchant = Merchant (MerchantId "m") Nothing
      , txCategory = Nothing
      , txOriginalAmount = krw 100
      , txBilledAmount = krw 100
      , txChannel = DirectCard
      , txGeography = Domestic
      , txAttributes = Set.empty
      }

reversal :: String -> String -> String -> LedgerEvent
reversal ident target when = PurchaseReversed (Reversal (ReversalId (read (show ident))) (TransactionId (read (show target))) (inst when) Nothing)

spec :: Spec
spec = describe "CardEngine.Types.Ledger" $ do
  describe "validateLedger" $ do
    it "accepts purchases and matching reversals" $
      validateLedger (Ledger 1 [purchase "a" "2025-03-01T00:00:00Z", reversal "r1" "a" "2025-03-02T00:00:00Z"]) `shouldBe` Right ()
    it "rejects duplicate transaction ids" $
      validateLedger (Ledger 1 [purchase "a" "2025-03-01T00:00:00Z", purchase "a" "2025-03-02T00:00:00Z"]) `shouldBe` Left (DuplicateTransactionId (TransactionId "a"))
    it "rejects reversals of unknown purchases" $
      validateLedger (Ledger 1 [reversal "r1" "ghost" "2025-03-02T00:00:00Z"]) `shouldBe` Left (UnknownReversalTarget (ReversalId "r1") (TransactionId "ghost"))
    it "rejects reversing the same purchase twice" $
      validateLedger (Ledger 1 [purchase "a" "2025-03-01T00:00:00Z", reversal "r1" "a" "2025-03-02T00:00:00Z", reversal "r2" "a" "2025-03-03T00:00:00Z"]) `shouldBe` Left (TransactionReversedTwice (TransactionId "a"))
    it "rejects reversals dated before the purchase" $
      validateLedger (Ledger 1 [purchase "a" "2025-03-05T00:00:00Z", reversal "r1" "a" "2025-03-02T00:00:00Z"]) `shouldBe` Left (ReversalBeforePurchase (ReversalId "r1") (TransactionId "a"))
    it "rejects unsupported ledger versions" $
      validateLedger (Ledger 2 []) `shouldBe` Left (UnsupportedLedgerVersion 2)

  describe "JSON" $ do
    it "parses purchase and reversal events" $ do
      let raw =
            "{\"ledger_version\":1,\"events\":[{\"type\":\"purchase\",\"transaction\":{\"id\":\"tx-1\",\"occurred_at\":\"2025-03-05T10:00:00+09:00\",\"merchant\":\"coupang\",\"billed_amount\":{\"KRW\":60000}}},{\"type\":\"reversal\",\"id\":\"rev-1\",\"reverses\":\"tx-1\",\"occurred_at\":\"2025-03-06T10:00:00+09:00\"}]}"
      case eitherDecode raw of
        Left err -> expectationFailure err
        Right l -> do
          length (ledgerTransactions l) `shouldBe` 1
          map revReverses (ledgerReversals l) `shouldBe` [TransactionId "tx-1"]
    it "refuses partial refunds explicitly rather than ignoring them" $
      (eitherDecode "{\"ledger_version\":1,\"events\":[{\"type\":\"partial_refund\"}]}" :: Either String Ledger)
        `shouldSatisfy` either (const True) (const False)
