module CardEngine.Types.MoneySpec (spec) where

import CardEngine.Types.Money
import Data.Aeson (decode, encode)
import Data.Aeson qualified as A
import Data.ByteString.Lazy.Char8 qualified as BL
import Test.Hspec
import Test.Hspec.QuickCheck (prop)

spec :: Spec
spec = describe "CardEngine.Types.Money" $ do
  describe "currency safety" $ do
    it "refuses to add different currencies" $
      addMoney (krw 1000) (usdCents 100) `shouldBe` Left (CurrencyMismatch KRW USD)
    it "refuses to compare different currencies" $
      compareMoney (krw 1) (usdCents 1) `shouldBe` Left (CurrencyMismatch KRW USD)
    it "sums in an explicit currency and rejects strays" $ do
      sumMoney KRW [krw 1, krw 2, krw 3] `shouldBe` Right (krw 6)
      sumMoney KRW [] `shouldBe` Right (krw 0)
      sumMoney KRW [krw 1, usdCents 2] `shouldBe` Left (CurrencyMismatch USD KRW)
    prop "addition is associative within one currency" $ \a b c ->
      let m = krw
       in (addMoney (m a) (m b) >>= addMoney (m c)) `shouldBe` (addMoney (m b) (m c) >>= addMoney (m a))

  describe "currency parsing" $ do
    it "normalises well-known codes to constructors" $ do
      parseCurrency "krw" `shouldBe` Right KRW
      parseCurrency " USD " `shouldBe` Right USD
      parseCurrency "JPY" `shouldBe` Right (CurrencyCode "JPY")
    it "rejects malformed codes" $
      parseCurrency "krw1" `shouldSatisfy` either (const True) (const False)

  describe "rates and rounding" $ do
    it "applies exact rational percentages" $
      applyRate RoundDown (Rate (1 / 20)) (krw 60000) `shouldBe` krw 3000
    it "rounds down fractional minor units by default" $
      applyRate RoundDown (Rate (1 / 20)) (krw 12345) `shouldBe` krw 617
    it "supports half-up and up rounding explicitly" $ do
      applyRate RoundHalfUp (Rate (1 / 20)) (krw 12345) `shouldBe` krw 617
      applyRate RoundHalfUp (Rate (1 / 20)) (krw 12350) `shouldBe` krw 618
      applyRate RoundUp (Rate (1 / 20)) (krw 12345) `shouldBe` krw 618
    it "rejects negative rates" $
      mkRate (-1 / 100) `shouldBe` Left (NegativeRate (-1 / 100))

  describe "JSON" $ do
    it "encodes KRW as a single-key object in major units" $
      BL.unpack (encode (krw 300000)) `shouldBe` "{\"KRW\":300000}"
    it "encodes USD cents as a decimal" $
      BL.unpack (encode (usdCents 1234)) `shouldBe` "{\"USD\":12.34}"
    it "decodes USD decimals into cents" $
      decode "{\"USD\": 200}" `shouldBe` Just (usdCents 20000)
    it "rejects amounts with too much precision for the currency" $
      (decode "{\"KRW\": 100.5}" :: Maybe Money) `shouldBe` Nothing
    it "rejects multi-key objects" $
      (decode "{\"KRW\": 1, \"USD\": 2}" :: Maybe Money) `shouldBe` Nothing
    prop "round-trips KRW amounts" $ \n ->
      decode (encode (krw n)) `shouldBe` Just (krw n)
    prop "round-trips USD amounts" $ \n ->
      decode (encode (usdCents n)) `shouldBe` Just (usdCents n)
    it "round-trips terminating and repeating rates exactly" $ do
      decode (A.encode (Rate (1 / 20))) `shouldBe` Just (Rate (1 / 20))
      decode (A.encode (Rate (1 / 3))) `shouldBe` Just (Rate (1 / 3))
      decode "0.05" `shouldBe` Just (Rate (1 / 20))
      rateToScientific (Rate (1 / 3)) `shouldBe` Nothing
