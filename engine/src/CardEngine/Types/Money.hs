-- | Money, currency, and rates.
--
-- Money never silently combines currencies: every binary operation returns
-- @Either CurrencyMismatch@. There is deliberately no @Num Money@ instance and
-- no @Ord Money@ instance (ARCHITECTURE.md §8).
module CardEngine.Types.Money
  ( -- * Currency
    Currency (..)
  , currencyCode
  , parseCurrency
  , currencyMinorDigits

    -- * Money
  , Money (..)
  , CurrencyMismatch (..)
  , krw
  , usdCents
  , points
  , zeroMoney
  , mkMoney
  , addMoney
  , subMoney
  , sumMoney
  , minMoney
  , maxMoney
  , compareMoney
  , negateMoney
  , isZeroMoney
  , isNegativeMoney
  , clampNonNegative
  , moneyToScientific

    -- * Rate
  , Rate (..)
  , mkRate
  , RateError (..)
  , Rounding (..)
  , applyRate
  , roundRational
  , rateToScientific
  ) where

import CardEngine.Types.Ids (PointsId (..))
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, withObject, withScientific, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (Parser, prependFailure, typeMismatch)
import Data.Char (isAsciiUpper)
import Data.Ratio (denominator, numerator)
import Data.Scientific (Scientific, fromRationalRepetend, scientific)
import Data.Text (Text)
import Data.Text qualified as T

-- ---------------------------------------------------------------------------
-- Currency

-- | ISO-4217 currency, or a card's points programme. Points behave exactly
-- like a currency for the type system: point amounts never mix with won or
-- with another programme's points without an explicit conversion (the
-- programme's declared value per point). Rendered as @POINTS:<id>@.
data Currency
  = KRW
  | USD
  | CurrencyCode Text
  | Points PointsId
  deriving stock (Eq, Ord, Show)

currencyCode :: Currency -> Text
currencyCode = \case
  KRW -> "KRW"
  USD -> "USD"
  CurrencyCode c -> c
  Points (PointsId p) -> "POINTS:" <> p

-- | Parse an ISO-4217 code or @POINTS:<id>@. Normalises the well-known
-- constructors so that @parseCurrency "KRW" == Right KRW@.
parseCurrency :: Text -> Either Text Currency
parseCurrency raw
  | Just pid <- T.stripPrefix "POINTS:" (T.strip raw), not (T.null pid) = Right (Points (PointsId pid))
  | code == "KRW" = Right KRW
  | code == "USD" = Right USD
  | T.length code == 3 && T.all isAsciiUpper code = Right (CurrencyCode code)
  | otherwise = Left ("invalid currency code: " <> raw)
  where
    code = T.toUpper (T.strip raw)

-- | Number of minor-unit digits (ISO-4217 exponent). Unknown currencies
-- default to 2, which is documented engine behaviour, not an inference.
currencyMinorDigits :: Currency -> Int
currencyMinorDigits = \case
  KRW -> 0
  USD -> 2
  Points _ -> 0
  CurrencyCode "JPY" -> 0
  CurrencyCode "VND" -> 0
  CurrencyCode "KWD" -> 3
  CurrencyCode "BHD" -> 3
  CurrencyCode _ -> 2

instance ToJSON Currency where
  toJSON = String . currencyCode

instance FromJSON Currency where
  parseJSON (String s) = either (fail . T.unpack) pure (parseCurrency s)
  parseJSON v = typeMismatch "Currency" v

-- ---------------------------------------------------------------------------
-- Money

-- | An amount in the minor units of a currency (KRW: won, USD: cents).
data Money = Money
  { moneyCurrency :: Currency
  , moneyMinorUnits :: Integer
  }
  deriving stock (Eq, Show)

data CurrencyMismatch = CurrencyMismatch Currency Currency
  deriving stock (Eq, Show)

krw :: Integer -> Money
krw = Money KRW

usdCents :: Integer -> Money
usdCents = Money USD

points :: PointsId -> Integer -> Money
points pid = Money (Points pid)

zeroMoney :: Currency -> Money
zeroMoney c = Money c 0

mkMoney :: Currency -> Integer -> Money
mkMoney = Money

sameCurrency :: Money -> Money -> Either CurrencyMismatch ()
sameCurrency a b
  | moneyCurrency a == moneyCurrency b = Right ()
  | otherwise = Left (CurrencyMismatch (moneyCurrency a) (moneyCurrency b))

liftMoney2 :: (Integer -> Integer -> Integer) -> Money -> Money -> Either CurrencyMismatch Money
liftMoney2 f a b = do
  sameCurrency a b
  pure (Money (moneyCurrency a) (f (moneyMinorUnits a) (moneyMinorUnits b)))

addMoney :: Money -> Money -> Either CurrencyMismatch Money
addMoney = liftMoney2 (+)

subMoney :: Money -> Money -> Either CurrencyMismatch Money
subMoney = liftMoney2 (-)

minMoney :: Money -> Money -> Either CurrencyMismatch Money
minMoney = liftMoney2 min

maxMoney :: Money -> Money -> Either CurrencyMismatch Money
maxMoney = liftMoney2 max

-- | Sum in an explicitly stated currency; the empty sum is zero of that
-- currency. Any element of another currency is a mismatch.
sumMoney :: Currency -> [Money] -> Either CurrencyMismatch Money
sumMoney c = foldr step (Right (zeroMoney c))
  where
    step m acc = acc >>= addMoney m

compareMoney :: Money -> Money -> Either CurrencyMismatch Ordering
compareMoney a b = do
  sameCurrency a b
  pure (compare (moneyMinorUnits a) (moneyMinorUnits b))

negateMoney :: Money -> Money
negateMoney (Money c n) = Money c (negate n)

isZeroMoney :: Money -> Bool
isZeroMoney = (== 0) . moneyMinorUnits

isNegativeMoney :: Money -> Bool
isNegativeMoney = (< 0) . moneyMinorUnits

clampNonNegative :: Money -> Money
clampNonNegative (Money c n) = Money c (max 0 n)

-- | Major-unit decimal representation (KRW 300000 -> 300000, USD 1234 -> 12.34).
moneyToScientific :: Money -> Scientific
moneyToScientific (Money c n) = scientific n (negate (currencyMinorDigits c))

-- | JSON form: a single-key object @{ "KRW": 300000 }@ where the number is in
-- major units. Amounts with more precision than the currency allows are
-- rejected rather than rounded.
instance ToJSON Money where
  toJSON m = object [Key.fromText (currencyCode (moneyCurrency m)) .= moneyToScientific m]

instance FromJSON Money where
  parseJSON = withObject "Money" $ \o ->
    case KM.toList o of
      [(k, v)] -> do
        cur <- either (fail . T.unpack) pure (parseCurrency (Key.toText k))
        prependFailure ("Money " <> T.unpack (currencyCode cur) <> ": ") (parseAmount cur v)
      _ -> fail "Money must be a single-key object such as {\"KRW\": 300000}"
    where
      parseAmount :: Currency -> Value -> Parser Money
      parseAmount cur = withScientific "amount" $ \s -> do
        let digits = currencyMinorDigits cur
            r = toRational s * (10 ^^ digits)
        if denominator r == 1
          then pure (Money cur (numerator r))
          else fail ("amount has more precision than " <> T.unpack (currencyCode cur) <> " allows (" <> show digits <> " minor digits)")

-- ---------------------------------------------------------------------------
-- Rate

-- | A dimensionless multiplier, e.g. 5% = 1/20. Exact rational arithmetic
-- so that 0.05 * 60000 is exactly 3000.
newtype Rate = Rate {unRate :: Rational}
  deriving stock (Show)
  deriving newtype (Eq, Ord)

data RateError = NegativeRate Rational
  deriving stock (Eq, Show)

-- | Rates are never negative. Percentage bounds (<= 1) are validated by the
-- compiler where the DSL requires them, not here.
mkRate :: Rational -> Either RateError Rate
mkRate r
  | r < 0 = Left (NegativeRate r)
  | otherwise = Right (Rate r)

-- | How fractional minor units are resolved after applying a rate. The
-- engine default for reward rules is 'RoundDown' (원 단위 절사); card programs
-- may state otherwise.
data Rounding
  = RoundDown
  | RoundHalfUp
  | RoundUp
  deriving stock (Eq, Ord, Show, Enum, Bounded)

roundRational :: Rounding -> Rational -> Integer
roundRational = \case
  RoundDown -> floor
  RoundUp -> ceiling
  RoundHalfUp -> \r -> floor (r + 1 / 2)

-- | Apply a rate to an amount, keeping the currency.
applyRate :: Rounding -> Rate -> Money -> Money
applyRate rounding (Rate r) (Money c n) = Money c (roundRational rounding (fromInteger n * r))

-- | Decimal rendering when the rate terminates; @Nothing@ for repeating decimals.
rateToScientific :: Rate -> Maybe Scientific
rateToScientific (Rate r) = case fromRationalRepetend (Just 64) r of
  Right (s, Nothing) -> Just s
  _ -> Nothing

instance ToJSON Rate where
  toJSON rate@(Rate r) = case rateToScientific rate of
    Just s -> Number s
    Nothing -> object ["numerator" .= numerator r, "denominator" .= denominator r]

instance FromJSON Rate where
  parseJSON (Number s) = either (fail . show) pure (mkRate (toRational s))
  parseJSON (Object o) = do
    n <- maybe (fail "rate object needs numerator") parseJSON (KM.lookup "numerator" o)
    d <- maybe (fail "rate object needs denominator") parseJSON (KM.lookup "denominator" o)
    if d == (0 :: Integer)
      then fail "rate denominator must not be zero"
      else either (fail . show) pure (mkRate (fromInteger n / fromInteger d))
  parseJSON v = typeMismatch "Rate" v

instance ToJSON Rounding where
  toJSON = \case
    RoundDown -> "round_down"
    RoundHalfUp -> "round_half_up"
    RoundUp -> "round_up"

instance FromJSON Rounding where
  parseJSON = \case
    String "round_down" -> pure RoundDown
    String "round_half_up" -> pure RoundHalfUp
    String "round_up" -> pure RoundUp
    v -> typeMismatch "Rounding (round_down | round_half_up | round_up)" v
