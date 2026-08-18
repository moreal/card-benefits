-- | Phase 6: explicit FX environment, foreign-currency ledgers, foreign fees.
module CardEngine.Eval.FxSpec (spec) where

import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Transaction
import Data.Aeson (eitherDecode, encode)
import EvalTestUtil
import Test.Hspec

overseasCard :: [String]
overseasCard =
  simpleCardHeader
    <> [ "benefits:"
       , "  - {id: domestic, when: {geography: domestic}, reward: {percentage_off: 0.01}}"
       , "  - {id: overseas, when: {geography: overseas}, reward: {percentage_off: 0.02}}"
       , "fees:"
       , "  - {id: brand, kind: foreign_brand_fee, rate: 0.01}"
       , "  - {id: issuer, kind: issuer_foreign_service_fee, rate: 0.0018}"
       ]

usd :: Rational -> FxQuote
usd rate = FxQuote{fxBase = USD, fxQuote = KRW, fxRate = rate, fxObservedAt = Nothing, fxSource = FxSourceUser, fxSnapshotId = Just "test-fx"}

usdPurchase :: String -> Integer -> Transaction
usdPurchase ident cents = (purchase ident "2025-03-05T10:00:00+09:00" "openai" 0){txOriginalAmount = usdCents cents, txBilledAmount = usdCents cents, txGeography = Overseas}

spec :: Spec
spec = describe "CardEngine.Eval FX and foreign fees" $ do
  it "converts foreign-currency amounts with the supplied quote before evaluating" $ do
    let env = (mkEnv (2025, 3) (2025, 3)){envFxQuotes = [usd 1350]}
        e = evalOkWith env (programFromYaml overseasCard) (ledgerOf [PurchasePosted (usdPurchase "t1" 10000)])
    rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "overseas", krw 2700)]
    evForeignFees e `shouldBe` krw 1593 -- 1,350 brand + 243 issuer
    evNetCardValue e `shouldBe` krw 1107
    [(o, b, r) | FxApplied _ o b r _ _ <- evTrace e] `shouldBe` [(usdCents 10000, krw 135000, 1350)]
    emFxSnapshotIds (evMeta e) `shouldBe` ["test-fx"]
  it "rounds converted amounts down to the billing currency's minor unit" $ do
    let env = (mkEnv (2025, 3) (2025, 3)){envFxQuotes = [usd (13503 / 10)]}
        e = evalOkWith env (programFromYaml overseasCard) (ledgerOf [PurchasePosted (usdPurchase "t1" 1)])
    -- \$0.01 × 1350.3 = 13.503 → ₩13
    [b | FxApplied _ _ b _ _ _ <- evTrace e] `shouldBe` [krw 13]
  it "refuses foreign-currency transactions without a quote instead of guessing" $
    evaluate (mkEnv (2025, 3) (2025, 3)) (programFromYaml overseasCard) (ledgerOf [PurchasePosted (usdPurchase "t1" 10000)])
      `shouldBe` Left (MissingFxQuote (TransactionId "t1") USD KRW)
  it "refuses ambiguous quotes for the same pair" $ do
    let env = (mkEnv (2025, 3) (2025, 3)){envFxQuotes = [usd 1350, usd 1400]}
    evaluate env (programFromYaml overseasCard) (ledgerOf [PurchasePosted (usdPurchase "t1" 10000)])
      `shouldBe` Left (AmbiguousFxQuote (TransactionId "t1") USD KRW)
  it "does not apply an inverse quote silently" $ do
    let env = (mkEnv (2025, 3) (2025, 3)){envFxQuotes = [FxQuote KRW USD (1 / 1350) Nothing FxSourceUser Nothing]}
    evaluate env (programFromYaml overseasCard) (ledgerOf [PurchasePosted (usdPurchase "t1" 10000)])
      `shouldBe` Left (MissingFxQuote (TransactionId "t1") USD KRW)
  it "charges no foreign fees on domestic transactions" $ do
    let e = evalOkWith (mkEnv (2025, 3) (2025, 3)) (programFromYaml overseasCard) (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100000)])
    evForeignFees e `shouldBe` krw 0
    rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "domestic", krw 1000)]
  it "parses ledgers that carry only an original amount" $ do
    let raw = "{\"ledger_version\":1,\"events\":[{\"type\":\"purchase\",\"transaction\":{\"id\":\"t1\",\"occurred_at\":\"2025-03-05T10:00:00+09:00\",\"merchant\":\"openai\",\"geography\":\"overseas\",\"original_amount\":{\"USD\":200}}}]}"
    case eitherDecode raw of
      Left err -> expectationFailure err
      Right l -> do
        let env = (mkEnv (2025, 3) (2025, 3)){envFxQuotes = [usd 1350]}
            e = evalOkWith env (programFromYaml overseasCard) l
        rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "overseas", krw 5400)]
  it "round-trips FX quotes and environments through JSON" $ do
    let env = defaultEnvironment{envFxQuotes = [usd 1350, usd (1 / 3)]}
    fmap envFxQuotes (eitherDecode (encode env)) `shouldBe` Right [usd 1350, usd (1 / 3)]
