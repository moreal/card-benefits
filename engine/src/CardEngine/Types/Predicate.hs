-- | Closed, composable transaction eligibility language (ARCHITECTURE.md §12).
module CardEngine.Types.Predicate
  ( TxPredicate (..)
  , TimeRange (..)
  , Weekday (..)
  , MerchantGroups (..)
  , lookupMerchantGroup
  , PredicateEnv (..)
  , PredicateError (..)
  , evalPredicate
  , predicateReferences
  , predicateMoney
  , timeOfDayMinutes
  , inTimeRange
  ) where

import CardEngine.Types.Ids
import CardEngine.Types.Money (CurrencyMismatch, Money, compareMoney)
import CardEngine.Types.Time (Instant (..), TimeZoneOffset (..), localDayOf)
import CardEngine.Types.Transaction
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, withObject, (.:), (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (Parser, typeMismatch)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time (DayOfWeek (..), TimeZone (..), dayOfWeek, localTimeOfDay, todHour, todMin, utcToLocalTime)
import Text.Read (readMaybe)

data TxPredicate
  = MerchantIn MerchantGroupId
  | MerchantIs MerchantId
  | CategoryIs MerchantCategory
  | GeographyIs TransactionGeography
  | ChannelIs PaymentChannel
  | -- | Compared against the billed amount.
    AmountAtLeast Money
  | HasAttribute TransactionAttribute
  | -- | Approval (occurred) time of day in the issuer's zone, half-open
    -- [from, to); ranges with from > to wrap past midnight (e.g. 21:00–09:00).
    TimeOfDayIn TimeRange
  | -- | Local day of week of the approval (occurred) time.
    DayOfWeekIn [Weekday]
  | AllOf [TxPredicate]
  | AnyOf [TxPredicate]
  | Not TxPredicate
  deriving stock (Eq, Show)

-- | Minutes since midnight, local time.
data TimeRange = TimeRange
  { trFromMinutes :: Int
  , trToMinutes :: Int
  }
  deriving stock (Eq, Show)

-- | "HH:MM" → minutes since midnight.
timeOfDayMinutes :: Text -> Either Text Int
timeOfDayMinutes t = case T.splitOn ":" (T.strip t) of
  [hh, mm]
    | Just h <- readMaybe (T.unpack hh)
    , Just m <- readMaybe (T.unpack mm)
    , h >= 0
    , h <= 24
    , m >= 0
    , m < 60
    , h * 60 + m <= 24 * 60 ->
        Right (h * 60 + m)
  _ -> Left ("invalid time of day (expected HH:MM): " <> t)

renderMinutes :: Int -> Text
renderMinutes n = T.pack (pad (n `div` 60) <> ":" <> pad (n `mod` 60))
  where
    pad x = (if x < 10 then "0" else "") <> show x

instance ToJSON TimeRange where
  toJSON r = object ["from" .= renderMinutes (trFromMinutes r), "to" .= renderMinutes (trToMinutes r)]

instance FromJSON TimeRange where
  parseJSON = withObject "time_of_day" $ \o -> do
    f <- o .: "from"
    t <- o .: "to"
    TimeRange <$> either (fail . T.unpack) pure (timeOfDayMinutes f) <*> either (fail . T.unpack) pure (timeOfDayMinutes t)

-- | @[from, to)@; a range whose @from@ is after its @to@ wraps past midnight.
inTimeRange :: TimeRange -> Int -> Bool
inTimeRange (TimeRange f t) m
  | f == t = True -- a degenerate range means "all day"
  | f < t = m >= f && m < t
  | otherwise = m >= f || m < t

newtype Weekday = Weekday DayOfWeek
  deriving stock (Eq, Show)

weekdayNames :: [(Text, DayOfWeek)]
weekdayNames = [("monday", Monday), ("tuesday", Tuesday), ("wednesday", Wednesday), ("thursday", Thursday), ("friday", Friday), ("saturday", Saturday), ("sunday", Sunday)]

instance ToJSON Weekday where
  toJSON (Weekday d) = String (maybe "?" id (lookup d [(v, k) | (k, v) <- weekdayNames]))

instance FromJSON Weekday where
  parseJSON (String s) = maybe (fail ("unknown weekday " <> T.unpack s)) (pure . Weekday) (lookup (T.toLower s) weekdayNames)
  parseJSON v = typeMismatch "weekday" v

-- | What predicate evaluation needs besides the transaction: merchant group
-- data and the issuer's time zone (for time-of-day and weekday tests).
data PredicateEnv = PredicateEnv
  { peGroups :: MerchantGroups
  , peZone :: TimeZoneOffset
  }

-- | Merchant group definitions are data, never evaluator code.
newtype MerchantGroups = MerchantGroups {unMerchantGroups :: Map MerchantGroupId (Set MerchantId)}
  deriving stock (Eq, Show)

lookupMerchantGroup :: MerchantGroupId -> MerchantGroups -> Maybe (Set MerchantId)
lookupMerchantGroup g (MerchantGroups m) = Map.lookup g m

data PredicateError
  = UnknownMerchantGroup MerchantGroupId
  | PredicateCurrencyMismatch CurrencyMismatch
  deriving stock (Eq, Show)

-- | Total, pure evaluation. Errors only arise from references the compiler
-- should already have rejected (unknown group, currency mismatch).
evalPredicate :: PredicateEnv -> TxPredicate -> Transaction -> Either PredicateError Bool
evalPredicate env p t = case p of
  MerchantIn g -> case lookupMerchantGroup g (peGroups env) of
    Nothing -> Left (UnknownMerchantGroup g)
    Just members -> Right (Set.member (merchantId (txMerchant t)) members)
  MerchantIs m -> Right (merchantId (txMerchant t) == m)
  CategoryIs c -> Right (txCategory t == Just c)
  GeographyIs g -> Right (txGeography t == g)
  ChannelIs c -> Right (txChannel t == c)
  AmountAtLeast m -> case compareMoney (txBilledAmount t) m of
    Left err -> Left (PredicateCurrencyMismatch err)
    Right o -> Right (o /= LT)
  HasAttribute a -> Right (Set.member a (txAttributes t))
  TimeOfDayIn range -> Right (inTimeRange range localMinutes)
  DayOfWeekIn days -> Right (Weekday (dayOfWeek (localDayOf (peZone env) (txOccurredAt t))) `elem` days)
  AllOf ps -> and <$> traverse (\q -> evalPredicate env q t) ps
  AnyOf ps -> or <$> traverse (\q -> evalPredicate env q t) ps
  Not q -> not <$> evalPredicate env q t
  where
    localMinutes =
      let TimeZoneOffset mins = peZone env
          tod = localTimeOfDay (utcToLocalTime (TimeZone mins False "") (instantUtc (txOccurredAt t)))
       in todHour tod * 60 + todMin tod

-- | Merchant groups referenced anywhere in the predicate.
predicateReferences :: TxPredicate -> Set MerchantGroupId
predicateReferences = \case
  MerchantIn g -> Set.singleton g
  AllOf ps -> Set.unions (map predicateReferences ps)
  AnyOf ps -> Set.unions (map predicateReferences ps)
  Not q -> predicateReferences q
  _ -> Set.empty

-- | Money literals inside the predicate (for currency validation).
predicateMoney :: TxPredicate -> [Money]
predicateMoney = \case
  AmountAtLeast m -> [m]
  AllOf ps -> concatMap predicateMoney ps
  AnyOf ps -> concatMap predicateMoney ps
  Not q -> predicateMoney q
  _ -> []

-- | JSON is a single-key object, e.g. @{"merchant_group": "major-online-malls"}@
-- or @{"all_of": [ ... ]}@. This is both the Surface and the Core encoding;
-- there is no separate string formula syntax.
instance ToJSON TxPredicate where
  toJSON = \case
    MerchantIn g -> object ["merchant_group" .= g]
    MerchantIs m -> object ["merchant" .= m]
    CategoryIs c -> object ["category" .= c]
    GeographyIs g -> object ["geography" .= g]
    ChannelIs c -> object ["channel" .= c]
    AmountAtLeast m -> object ["amount_at_least" .= m]
    HasAttribute a -> object ["attribute" .= a]
    TimeOfDayIn r -> object ["time_of_day" .= r]
    DayOfWeekIn ds -> object ["day_of_week" .= ds]
    AllOf ps -> object ["all_of" .= ps]
    AnyOf ps -> object ["any_of" .= ps]
    Not q -> object ["not" .= q]

instance FromJSON TxPredicate where
  parseJSON = withObject "TxPredicate" $ \o ->
    case KM.toList o of
      [(k, v)] -> parseKey (Key.toText k) v
      [] -> fail "predicate object must have exactly one key"
      _ -> fail "predicate object must have exactly one key (wrap several in all_of / any_of)"
    where
      parseKey :: Text -> Value -> Parser TxPredicate
      parseKey k v = case k of
        "merchant_group" -> MerchantIn <$> parseJSON v
        "merchant" -> MerchantIs <$> parseJSON v
        "category" -> CategoryIs <$> parseJSON v
        "geography" -> GeographyIs <$> parseJSON v
        "channel" -> ChannelIs <$> parseJSON v
        "amount_at_least" -> AmountAtLeast <$> parseJSON v
        "attribute" -> HasAttribute <$> parseJSON v
        "time_of_day" -> TimeOfDayIn <$> parseJSON v
        "day_of_week" -> DayOfWeekIn <$> parseJSON v
        "all_of" -> AllOf <$> parseJSON v
        "any_of" -> AnyOf <$> parseJSON v
        "not" -> Not <$> parseJSON v
        other -> fail ("unknown predicate key: " <> show other)
