-- | Evaluation environment (ARCHITECTURE.md §20): everything the pure
-- evaluator needs besides the program and the ledger. No network, no
-- database, no clock.
module CardEngine.Eval.Environment
  ( EvalEnvironment (..)
  , FeeMode (..)
  , FxQuote (..)
  , FxSource (..)
  , fxSourceText
  , defaultEnvironment
  , convertWithQuote
  ) where

import CardEngine.Types.Ids (MetricId)
import CardEngine.Types.Money (Currency, Money (..), currencyMinorDigits)
import CardEngine.Types.Time (MonthKey)
import Data.Aeson
  ( FromJSON (..)
  , ToJSON (..)
  , Value (..)
  , object
  , withObject
  , (.!=)
  , (.:)
  , (.:?)
  , (.=)
  )
import Data.Aeson.Types (Parser, typeMismatch)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Ratio (denominator, numerator)
import Data.Scientific (fromRationalRepetend)
import Data.Text (Text)
import Data.Time (Day, UTCTime)

-- | Annual-fee policy (ARCHITECTURE.md §16).
data FeeMode
  = -- | The user is choosing which card to hold: charge the annual fee over
    -- the analysis horizon (once per started 12-month span).
    AcquisitionMode
  | -- | The user already owns the card: the current fee is sunk; charge only
    -- renewals whose anniversary falls inside the horizon.
    ExistingPortfolioMode
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON FeeMode where
  toJSON = \case
    AcquisitionMode -> "acquisition"
    ExistingPortfolioMode -> "existing_portfolio"

instance FromJSON FeeMode where
  parseJSON = \case
    String "acquisition" -> pure AcquisitionMode
    String "existing_portfolio" -> pure ExistingPortfolioMode
    v -> typeMismatch "FeeMode (acquisition | existing_portfolio)" v

data FxSource
  = FxSourceUser
  | FxSourceNamed Text
  deriving stock (Eq, Show)

fxSourceText :: FxSource -> Text
fxSourceText = \case
  FxSourceUser -> "user"
  FxSourceNamed t -> t

instance ToJSON FxSource where
  toJSON = \case
    FxSourceUser -> "user"
    FxSourceNamed t -> String t

instance FromJSON FxSource where
  parseJSON = \case
    String "user" -> pure FxSourceUser
    String t -> pure (FxSourceNamed t)
    v -> typeMismatch "FxSource" v

-- | An explicit FX quote supplied by the caller (ARCHITECTURE.md §17). The
-- evaluator never fetches rates.
data FxQuote = FxQuote
  { fxBase :: Currency
  , fxQuote :: Currency
  , fxRate :: Rational
  -- ^ 1 base = rate quote (e.g. USD→KRW 1350).
  , fxObservedAt :: Maybe UTCTime
  , fxSource :: FxSource
  , fxSnapshotId :: Maybe Text
  }
  deriving stock (Eq, Show)

instance ToJSON FxQuote where
  toJSON q =
    object
      [ "base" .= fxBase q
      , "quote" .= fxQuote q
      , "rate" .= rateJson (fxRate q)
      , "observed_at" .= fxObservedAt q
      , "source" .= fxSource q
      , "snapshot_id" .= fxSnapshotId q
      ]
    where
      -- exact decimal when it terminates, otherwise an explicit fraction
      rateJson r = case fromRationalRepetend (Just 64) r of
        Right (s, Nothing) -> toJSON s
        _ -> object ["numerator" .= numerator r, "denominator" .= denominator r]

instance FromJSON FxQuote where
  parseJSON = withObject "FxQuote" $ \o ->
    FxQuote
      <$> o .: "base"
      <*> o .: "quote"
      <*> (o .: "rate" >>= parseRational)
      <*> o .:? "observed_at"
      <*> o .:? "source" .!= FxSourceUser
      <*> o .:? "snapshot_id"

-- | Convert an amount in the quote's base currency to its quote currency,
-- rounding down to the target's minor unit (원 미만 절사; documented in
-- docs/decisions/0003).
convertWithQuote :: FxQuote -> Money -> Money
convertWithQuote q (Money _ minor) =
  let baseMajor = fromInteger minor / (10 ^^ currencyMinorDigits (fxBase q)) :: Rational
      quoteMajor = baseMajor * fxRate q
      quoteMinor = quoteMajor * (10 ^^ currencyMinorDigits (fxQuote q))
   in Money (fxQuote q) (floor quoteMinor)

parseRational :: Value -> Parser Rational
parseRational = \case
  Number s -> pure (toRational s)
  Object o -> do
    n <- o .: "numerator" :: Parser Integer
    d <- o .: "denominator" :: Parser Integer
    if d == 0 then fail "denominator must not be zero" else pure (fromInteger n / fromInteger d)
  v -> typeMismatch "rate (number or {numerator, denominator})" v

data EvalEnvironment = EvalEnvironment
  { envAnalysisPeriod :: Maybe (MonthKey, MonthKey)
  -- ^ Inclusive month range evaluated for rewards. 'Nothing' = derive from
  -- the ledger (first to last purchase month by the card's date basis).
  , envFxQuotes :: [FxQuote]
  , envMetricOverrides :: Map MetricId (Map MonthKey Money)
  -- ^ Metric values supplied for months the ledger does not cover, keyed by
  -- metric and by the *measured* month (e.g. February spend used by March).
  -- An override wins over the ledger and is flagged in the trace.
  , envFeeMode :: FeeMode
  , envCardAnniversary :: Maybe Day
  -- ^ Card anniversary (renewal date) for 'ExistingPortfolioMode'.
  }
  deriving stock (Eq, Show)

defaultEnvironment :: EvalEnvironment
defaultEnvironment =
  EvalEnvironment
    { envAnalysisPeriod = Nothing
    , envFxQuotes = []
    , envMetricOverrides = Map.empty
    , envFeeMode = AcquisitionMode
    , envCardAnniversary = Nothing
    }

instance ToJSON EvalEnvironment where
  toJSON e =
    object
      [ "analysis_period" .= fmap (\(a, b) -> object ["from" .= a, "to" .= b]) (envAnalysisPeriod e)
      , "fx_quotes" .= envFxQuotes e
      , "metric_overrides" .= envMetricOverrides e
      , "fee_mode" .= envFeeMode e
      , "card_anniversary" .= envCardAnniversary e
      ]

instance FromJSON EvalEnvironment where
  parseJSON = withObject "EvalEnvironment" $ \o -> do
    period <- o .:? "analysis_period"
    range <- case period of
      Nothing -> pure Nothing
      Just v -> flip (withObject "analysis_period") v $ \p -> Just <$> ((,) <$> p .: "from" <*> p .: "to")
    EvalEnvironment range
      <$> o .:? "fx_quotes" .!= []
      <*> o .:? "metric_overrides" .!= Map.empty
      <*> o .:? "fee_mode" .!= AcquisitionMode
      <*> o .:? "card_anniversary"
