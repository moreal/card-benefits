module CardEngine.Types.TimeSpec (spec) where

import CardEngine.Types.Time
import Data.Aeson (decode, encode)
import Data.Time (fromGregorian)
import Test.Hspec
import Test.Hspec.QuickCheck (prop)

inst :: String -> Instant
inst s = either (error . show) id (parseInstant (read (show s)))

spec :: Spec
spec = describe "CardEngine.Types.Time" $ do
  describe "Instant" $ do
    it "parses offsets and orders by UTC" $ do
      let a = inst "2025-03-01T08:00:00+09:00"
          b = inst "2025-03-01T00:00:00Z"
      compare a b `shouldBe` LT
    it "rejects naive local times" $
      parseInstant "2025-03-01T08:00:00" `shouldSatisfy` either (const True) (const False)
    it "buckets by the issuer's local calendar, not UTC" $ do
      -- 2025-03-31 20:00Z is already 2025-04-01 05:00 in KST.
      let i = inst "2025-03-31T20:00:00Z"
      monthKeyOf kstOffset i `shouldBe` MonthKey 2025 4
      monthKeyOf (TimeZoneOffset 0) i `shouldBe` MonthKey 2025 3
      localDayOf kstOffset i `shouldBe` fromGregorian 2025 4 1

  describe "TimeZoneOffset" $ do
    it "parses and renders +HH:MM" $ do
      parseTimeZoneOffset "+09:00" `shouldBe` Right kstOffset
      renderTimeZoneOffset kstOffset `shouldBe` "+09:00"
      parseTimeZoneOffset "-05:30" `shouldBe` Right (TimeZoneOffset (-330))
      renderTimeZoneOffset (TimeZoneOffset (-330)) `shouldBe` "-05:30"
    it "rejects garbage" $
      parseTimeZoneOffset "KST" `shouldSatisfy` either (const True) (const False)

  describe "MonthKey" $ do
    it "adds months across year boundaries" $ do
      addMonths 1 (MonthKey 2025 12) `shouldBe` MonthKey 2026 1
      addMonths (-1) (MonthKey 2025 1) `shouldBe` MonthKey 2024 12
      addMonths (-2) (MonthKey 2025 1) `shouldBe` MonthKey 2024 11
    prop "addMonths is a group action" $ \(y, m) (n :: Int) (k :: Int) ->
      let base = MonthKey (fromIntegral (y :: Int)) (1 + abs m `mod` 12)
       in addMonths k (addMonths n base) `shouldBe` addMonths (n + k) base
    it "renders and parses YYYY-MM" $ do
      renderMonthKey (MonthKey 2025 3) `shouldBe` "2025-03"
      parseMonthKey "2025-03" `shouldBe` Right (MonthKey 2025 3)
      parseMonthKey "2025-13" `shouldSatisfy` either (const True) (const False)
      decode (encode (MonthKey 2024 12)) `shouldBe` Just (MonthKey 2024 12)
    it "enumerates inclusive ranges" $
      monthKeysBetween (MonthKey 2025 11) (MonthKey 2026 2)
        `shouldBe` [MonthKey 2025 11, MonthKey 2025 12, MonthKey 2026 1, MonthKey 2026 2]

  describe "Window" $ do
    it "resolves the referenced month" $ do
      windowMonth PreviousCalendarMonth (MonthKey 2025 3) `shouldBe` MonthKey 2025 2
      windowMonth CurrentCalendarMonth (MonthKey 2025 3) `shouldBe` MonthKey 2025 3
      windowMonth (CalendarMonthsAgo 2) (MonthKey 2025 3) `shouldBe` MonthKey 2025 1
    it "round-trips JSON" $ do
      decode (encode PreviousCalendarMonth) `shouldBe` Just PreviousCalendarMonth
      decode (encode (CalendarMonthsAgo 2)) `shouldBe` Just (CalendarMonthsAgo 2)
