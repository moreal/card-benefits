-- | Time primitives: instants, calendar months, date bases, and windows.
--
-- Instants are stored in UTC and projected onto the issuer's local calendar
-- with an explicit fixed offset ('TimeZone'), which keeps period bucketing
-- deterministic and independent of the host machine.
module CardEngine.Types.Time
  ( Instant (..)
  , parseInstant
  , renderInstant
  , localDayOf
  , MonthKey (..)
  , monthKeyOfDay
  , monthKeyOf
  , addMonths
  , monthKeysBetween
  , renderMonthKey
  , parseMonthKey
  , DateBasis (..)
  , Period (..)
  , Window (..)
  , windowMonth
  , TimeZoneOffset (..)
  , kstOffset
  , parseTimeZoneOffset
  , renderTimeZoneOffset
  ) where

import Data.Aeson (FromJSON (..), FromJSONKey (..), FromJSONKeyFunction (..), ToJSON (..), ToJSONKey (..), Value (..))
import Data.Aeson.Types (toJSONKeyText, typeMismatch)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time
  ( Day
  , LocalTime (..)
  , TimeZone (..)
  , UTCTime
  , ZonedTime
  , fromGregorian
  , toGregorian
  , utcToLocalTime
  , zonedTimeToUTC
  )
import Data.Time.Format.ISO8601 (iso8601ParseM, iso8601Show)
import Text.Read (readMaybe)

-- ---------------------------------------------------------------------------
-- Instant

-- | A point in time. Ordered by UTC so ordering is total and deterministic.
newtype Instant = Instant {instantUtc :: UTCTime}
  deriving stock (Show)
  deriving newtype (Eq, Ord)

-- | Accepts ISO-8601 with an explicit offset (@2025-03-05T10:00:00+09:00@) or
-- @Z@. Timestamps without an offset are rejected: a naive local time cannot
-- be bucketed deterministically.
parseInstant :: Text -> Either Text Instant
parseInstant t =
  case (iso8601ParseM s :: Maybe ZonedTime) of
    Just zoned -> Right (Instant (zonedTimeToUTC zoned))
    Nothing -> case (iso8601ParseM s :: Maybe UTCTime) of
      Just utc -> Right (Instant utc)
      Nothing -> Left ("invalid instant (need ISO-8601 with offset, e.g. 2025-03-05T10:00:00+09:00): " <> t)
  where
    s = T.unpack t

renderInstant :: Instant -> Text
renderInstant = T.pack . iso8601Show . instantUtc

instance ToJSON Instant where
  toJSON = String . renderInstant

instance FromJSON Instant where
  parseJSON (String s) = either (fail . T.unpack) pure (parseInstant s)
  parseJSON v = typeMismatch "Instant" v

-- ---------------------------------------------------------------------------
-- Time zone offset

-- | Fixed UTC offset used to project instants onto the issuer's calendar.
newtype TimeZoneOffset = TimeZoneOffset {tzOffsetMinutes :: Int}
  deriving stock (Show)
  deriving newtype (Eq, Ord)

kstOffset :: TimeZoneOffset
kstOffset = TimeZoneOffset 540

toTimeZone :: TimeZoneOffset -> TimeZone
toTimeZone (TimeZoneOffset m) = TimeZone m False ""

-- | Parses @+09:00@ / @-05:30@ / @Z@.
parseTimeZoneOffset :: Text -> Either Text TimeZoneOffset
parseTimeZoneOffset raw
  | t == "Z" = Right (TimeZoneOffset 0)
  | Just (sign, rest) <- T.uncons t
  , sign == '+' || sign == '-'
  , [hh, mm] <- T.splitOn ":" rest
  , Just h <- readMaybe (T.unpack hh)
  , Just m <- readMaybe (T.unpack mm)
  , h >= 0
  , h <= 14
  , m >= 0
  , m < 60 =
      Right (TimeZoneOffset ((if sign == '-' then negate else id) (h * 60 + m)))
  | otherwise = Left ("invalid time zone offset (expected +HH:MM): " <> raw)
  where
    t = T.strip raw

renderTimeZoneOffset :: TimeZoneOffset -> Text
renderTimeZoneOffset (TimeZoneOffset m) =
  T.pack (sign : pad (abs m `div` 60) <> ":" <> pad (abs m `mod` 60))
  where
    sign = if m < 0 then '-' else '+'
    pad n = let s = show n in if length s < 2 then '0' : s else s

instance ToJSON TimeZoneOffset where
  toJSON = String . renderTimeZoneOffset

instance FromJSON TimeZoneOffset where
  parseJSON (String s) = either (fail . T.unpack) pure (parseTimeZoneOffset s)
  parseJSON v = typeMismatch "TimeZoneOffset" v

-- | Local calendar day of an instant in the given offset.
localDayOf :: TimeZoneOffset -> Instant -> Day
localDayOf tz (Instant utc) = localDay (utcToLocalTime (toTimeZone tz) utc)

-- ---------------------------------------------------------------------------
-- Calendar months

data MonthKey = MonthKey
  { mkYear :: Integer
  , mkMonth :: Int
  }
  deriving stock (Eq, Ord, Show)

monthKeyOfDay :: Day -> MonthKey
monthKeyOfDay d = let (y, m, _) = toGregorian d in MonthKey y m

monthKeyOf :: TimeZoneOffset -> Instant -> MonthKey
monthKeyOf tz = monthKeyOfDay . localDayOf tz

addMonths :: Int -> MonthKey -> MonthKey
addMonths n (MonthKey y m) =
  let total = y * 12 + fromIntegral (m - 1) + fromIntegral n
   in MonthKey (total `div` 12) (fromIntegral (total `mod` 12) + 1)

-- | Inclusive range of months.
monthKeysBetween :: MonthKey -> MonthKey -> [MonthKey]
monthKeysBetween from to
  | from > to = []
  | otherwise = takeWhile (<= to) (iterate (addMonths 1) from)

renderMonthKey :: MonthKey -> Text
renderMonthKey (MonthKey y m) = T.pack (show y <> "-" <> (if m < 10 then "0" else "") <> show m)

parseMonthKey :: Text -> Either Text MonthKey
parseMonthKey t = case T.splitOn "-" (T.strip t) of
  [ys, ms]
    | Just y <- readMaybe (T.unpack ys)
    , Just m <- readMaybe (T.unpack ms)
    , m >= 1
    , m <= 12 ->
        -- validate via fromGregorian round trip (clips invalid dates)
        let d = fromGregorian y m 1
         in if monthKeyOfDay d == MonthKey y m then Right (MonthKey y m) else Left ("invalid month: " <> t)
  _ -> Left ("invalid month (expected YYYY-MM): " <> t)

instance ToJSON MonthKey where
  toJSON = String . renderMonthKey

instance ToJSONKey MonthKey where
  toJSONKey = toJSONKeyText renderMonthKey

instance FromJSON MonthKey where
  parseJSON (String s) = either (fail . T.unpack) pure (parseMonthKey s)
  parseJSON v = typeMismatch "MonthKey" v

instance FromJSONKey MonthKey where
  fromJSONKey = FromJSONKeyTextParser (either (fail . T.unpack) pure . parseMonthKey)

-- ---------------------------------------------------------------------------
-- Date bases, periods, windows

-- | Which transaction date a rule or metric uses.
data DateBasis
  = OccurredDate
  | PostedDate
  | SettledDate
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON DateBasis where
  toJSON = \case
    OccurredDate -> "occurred_date"
    PostedDate -> "posted_date"
    SettledDate -> "settled_date"

instance FromJSON DateBasis where
  parseJSON = \case
    String "occurred_date" -> pure OccurredDate
    String "posted_date" -> pure PostedDate
    String "settled_date" -> pure SettledDate
    v -> typeMismatch "DateBasis (occurred_date | posted_date | settled_date)" v

-- | Period over which limits and pools reset. Pools are monthly; count and
-- reward limits may also be daily ("일 1회"). Calendar years are a future
-- extension.
data Period
  = CalendarMonth
  | CalendarDay
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON Period where
  toJSON = \case
    CalendarMonth -> "calendar_month"
    CalendarDay -> "calendar_day"

instance FromJSON Period where
  parseJSON = \case
    String "calendar_month" -> pure CalendarMonth
    String "calendar_day" -> pure CalendarDay
    v -> typeMismatch "Period (calendar_month | calendar_day)" v

-- | Window of a spend metric relative to the period being evaluated.
data Window
  = CurrentCalendarMonth
  | PreviousCalendarMonth
  | -- | 전전월: two months before the evaluated month.
    CalendarMonthsAgo Int
  deriving stock (Eq, Ord, Show)

-- | The month a window refers to when evaluating the given month.
windowMonth :: Window -> MonthKey -> MonthKey
windowMonth w m = case w of
  CurrentCalendarMonth -> m
  PreviousCalendarMonth -> addMonths (-1) m
  CalendarMonthsAgo n -> addMonths (negate n) m

instance ToJSON Window where
  toJSON = \case
    CurrentCalendarMonth -> "current_calendar_month"
    PreviousCalendarMonth -> "previous_calendar_month"
    CalendarMonthsAgo n -> toJSON (T.pack ("calendar_months_ago:" <> show n))

instance FromJSON Window where
  parseJSON = \case
    String "current_calendar_month" -> pure CurrentCalendarMonth
    String "previous_calendar_month" -> pure PreviousCalendarMonth
    String s
      | Just rest <- T.stripPrefix "calendar_months_ago:" s
      , Just n <- readMaybe (T.unpack rest)
      , n >= 0 ->
          pure (CalendarMonthsAgo n)
    v -> typeMismatch "Window (current_calendar_month | previous_calendar_month | calendar_months_ago:N)" v
