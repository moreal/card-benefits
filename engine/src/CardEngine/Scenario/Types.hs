-- | Spend Scenario DSL (ARCHITECTURE.md §18–§19). Card terms and user
-- behaviour stay separate: a scenario describes *demand* (what the user will
-- buy anyway) and *declared flexibility* (what an optimizer may change).
module CardEngine.Scenario.Types
  ( Scenario (..)
  , Horizon (..)
  , Recurrence (..)
  , DemandAmount (..)
  , demandBaseline
  , PaymentAlternative (..)
  , Batching (..)
  , Flexibility (..)
  , noFlexibility
  , Demand (..)
  , PurchaseTime (..)
  , noon
  , scenarioVersionSupported
  ) where

import CardEngine.Eval.Environment (FeeMode (..), FxQuote)
import CardEngine.Surface.Json (field, listField, optField, optFieldDefault, strictObject)
import CardEngine.Types.Ids
import CardEngine.Types.Money (Money)
import CardEngine.Types.Predicate (Weekday, timeOfDayMinutes)
import CardEngine.Types.Time (MonthKey)
import CardEngine.Types.Transaction (PaymentChannel (..), TransactionGeography (..))
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, (.=))
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (Parser, typeMismatch)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time (Day)

scenarioVersionSupported :: Int
scenarioVersionSupported = 1

data Horizon = Horizon
  { hzStartMonth :: MonthKey
  , hzMonths :: Int
  }
  deriving stock (Eq, Show)

instance FromJSON Horizon where
  parseJSON = strictObject "horizon" ["start_month", "months"] $ \o ->
    Horizon <$> field o "start_month" <*> field o "months"

instance ToJSON Horizon where
  toJSON h = object ["start_month" .= hzStartMonth h, "months" .= hzMonths h]

data Recurrence
  = Monthly
  | Once MonthKey
  deriving stock (Eq, Show)

instance FromJSON Recurrence where
  parseJSON = \case
    String "monthly" -> pure Monthly
    v@(Object _) -> flip (strictObject "recurrence" ["once"]) v $ \o' -> Once <$> field o' "once"
    v -> typeMismatch "recurrence (monthly | {once: YYYY-MM})" v

instance ToJSON Recurrence where
  toJSON = \case
    Monthly -> "monthly"
    Once m -> object ["once" .= m]

-- | Explicit demand semantics (ARCHITECTURE.md §19). Known spending defaults
-- to 'RequiredExact'; 'OptionalUpTo' is never turned into spending by the
-- engine or the optimizer.
data DemandAmount
  = RequiredExact Money
  | RequiredRange Money Money
  | OptionalUpTo Money
  deriving stock (Eq, Show)

instance FromJSON DemandAmount where
  parseJSON v@(Object o)
    | KM.member "required_exact" o = flip (strictObject "amount" ["required_exact"]) v $ \o' -> RequiredExact <$> field o' "required_exact"
    | KM.member "required_range" o = flip (strictObject "amount" ["required_range"]) v $ \o' -> do
        r <- field o' "required_range"
        flip (strictObject "required_range" ["min", "max"]) r $ \ro -> RequiredRange <$> field ro "min" <*> field ro "max"
    | KM.member "optional_up_to" o = flip (strictObject "amount" ["optional_up_to"]) v $ \o' -> OptionalUpTo <$> field o' "optional_up_to"
    | otherwise = RequiredExact <$> parseJSON v -- a bare {KRW: n} money object
  parseJSON v = typeMismatch "demand amount" v

instance ToJSON DemandAmount where
  toJSON = \case
    RequiredExact m -> toJSON m
    RequiredRange lo hi -> object ["required_range" .= object ["min" .= lo, "max" .= hi]]
    OptionalUpTo m -> object ["optional_up_to" .= m]

-- | Amount used when the scenario is evaluated without optimisation:
-- exact amounts as given, ranges at their lower bound, optional demand not
-- spent at all.
demandBaseline :: DemandAmount -> Maybe Money
demandBaseline = \case
  RequiredExact m -> Just m
  RequiredRange lo _ -> Just lo
  OptionalUpTo _ -> Nothing

-- | One way of paying for a demand (e.g. KRW via a domestic PG vs USD
-- overseas). The optimizer may choose only among supplied alternatives.
data PaymentAlternative = PaymentAlternative
  { paId :: Text
  , paGeography :: TransactionGeography
  , paAmount :: Money
  , paMerchant :: Maybe MerchantId
  , paChannel :: Maybe PaymentChannel
  , paDefault :: Bool
  }
  deriving stock (Eq, Show)

instance FromJSON PaymentAlternative where
  parseJSON = strictObject "payment alternative" ["id", "geography", "amount", "merchant", "channel", "default"] $ \o ->
    PaymentAlternative
      <$> field o "id"
      <*> optFieldDefault o "geography" Domestic
      <*> field o "amount"
      <*> optField o "merchant"
      <*> optField o "channel"
      <*> optFieldDefault o "default" False

instance ToJSON PaymentAlternative where
  toJSON a =
    object
      [ "id" .= paId a
      , "geography" .= paGeography a
      , "amount" .= paAmount a
      , "merchant" .= paMerchant a
      , "channel" .= paChannel a
      , "default" .= paDefault a
      ]

-- | How a recurring total may be split into transactions. @current@ is the
-- user's present behaviour (the baseline); the optimizer may choose any
-- count in [min, max] when @allowed@.
data Batching = Batching
  { btAllowed :: Bool
  , btCurrent :: Int
  , btMin :: Int
  , btMax :: Int
  }
  deriving stock (Eq, Show)

instance FromJSON Batching where
  parseJSON = strictObject "batching" ["allowed", "current_batches", "min_batches", "max_batches"] $ \o -> do
    allowed <- optFieldDefault o "allowed" False
    current <- optFieldDefault o "current_batches" 1
    mn <- optFieldDefault o "min_batches" current
    mx <- optFieldDefault o "max_batches" current
    pure (Batching allowed current mn mx)

instance ToJSON Batching where
  toJSON b = object ["allowed" .= btAllowed b, "current_batches" .= btCurrent b, "min_batches" .= btMin b, "max_batches" .= btMax b]

-- | Declared flexibility. Everything not listed here is immutable demand.
data Flexibility = Flexibility
  { flBatching :: Batching
  , flDateWindowDays :: Int
  -- ^ Purchases may move within [day_of_month, day_of_month + days].
  , flCardAssignment :: Bool
  }
  deriving stock (Eq, Show)

noFlexibility :: Flexibility
noFlexibility = Flexibility (Batching False 1 1 1) 0 False

instance FromJSON Flexibility where
  parseJSON = strictObject "flexibility" ["batching", "date_window", "card_assignment"] $ \o -> do
    batching <- optFieldDefault o "batching" (Batching False 1 1 1)
    window <- optField o "date_window"
    days <- case window of
      Nothing -> pure 0
      Just w -> flip (strictObject "date_window" ["days"]) w $ \wo -> field wo "days"
    card <- optField o "card_assignment"
    allowedCard <- case card of
      Nothing -> pure False
      Just c -> flip (strictObject "card_assignment" ["allowed"]) c $ \co -> optFieldDefault co "allowed" False
    pure (Flexibility batching days allowedCard)

instance ToJSON Flexibility where
  toJSON f =
    object
      [ "batching" .= flBatching f
      , "date_window" .= object ["days" .= flDateWindowDays f]
      , "card_assignment" .= object ["allowed" .= flCardAssignment f]
      ]

-- | Local time of day (issuer zone, @HH:MM@) at which a demand's purchases
-- are approved. Rules keyed on the approval time (e.g. 21:00–09:00 "night"
-- discounts) see exactly this time; the default is noon.
newtype PurchaseTime = PurchaseTime {purchaseMinutes :: Int}
  deriving stock (Eq, Show)

noon :: PurchaseTime
noon = PurchaseTime (12 * 60)

instance FromJSON PurchaseTime where
  parseJSON (String s) = case timeOfDayMinutes s of
    Right m | m < 24 * 60 -> pure (PurchaseTime m)
    Right _ -> fail "time_of_day must be before 24:00"
    Left err -> fail (T.unpack err)
  parseJSON v = typeMismatch "time_of_day (HH:MM)" v

instance ToJSON PurchaseTime where
  toJSON (PurchaseTime m) = String (T.pack (pad (m `div` 60) <> ":" <> pad (m `mod` 60)))
    where
      pad x = (if x < 10 then "0" else "") <> show x

-- | A demand item. Fixed and flexible demands share this type; a fixed
-- demand simply has 'noFlexibility'.
data Demand = Demand
  { dmId :: Text
  , dmDisplayName :: Maybe Text
  , dmRecurrence :: Recurrence
  , dmDayOfMonth :: Int
  -- ^ Day of month for the (first) purchase; clamped to month length.
  , dmTimeOfDay :: PurchaseTime
  , dmWeekday :: Maybe Weekday
  -- ^ When set, every generated purchase is moved to the nearest date with
  -- this weekday on or after its computed day (falling back to the nearest
  -- earlier one at the end of the month), e.g. weekend-only dining.
  , dmAmount :: DemandAmount
  , dmMerchant :: MerchantId
  , dmCategory :: Maybe MerchantCategory
  , dmChannel :: PaymentChannel
  , dmGeography :: TransactionGeography
  , dmAttributes :: [TransactionAttribute]
  , dmAlternatives :: [PaymentAlternative]
  , dmCard :: Maybe CardId
  -- ^ Fixed card assignment (used by the optimizer; comparison evaluates
  -- every card against the whole ledger).
  , dmFlexibility :: Flexibility
  }
  deriving stock (Eq, Show)

demandKeys :: [KM.Key]
demandKeys = ["id", "display_name", "recurrence", "day_of_month", "time_of_day", "weekday", "amount", "total_amount", "merchant", "category", "channel", "geography", "attributes", "alternatives", "card", "flexibility"]

parseDemand :: Bool -> Value -> Parser Demand
parseDemand flexible = strictObject (if flexible then "flexible demand" else "fixed demand") demandKeys $ \o -> do
  amountV <- optField o "amount"
  totalV <- optField o "total_amount"
  amount <- case (amountV, totalV) of
    (Just a, Nothing) -> pure a
    (Nothing, Just t) -> pure t
    (Nothing, Nothing) -> fail "demand needs amount (or total_amount)"
    (Just _, Just _) -> fail "demand must not have both amount and total_amount"
  flex <- optFieldDefault o "flexibility" noFlexibility
  Demand
    <$> field o "id"
    <*> optField o "display_name"
    <*> optFieldDefault o "recurrence" Monthly
    <*> optFieldDefault o "day_of_month" 1
    <*> optFieldDefault o "time_of_day" noon
    <*> optField o "weekday"
    <*> pure amount
    <*> field o "merchant"
    <*> optField o "category"
    <*> optFieldDefault o "channel" DirectCard
    <*> optFieldDefault o "geography" Domestic
    <*> listField o "attributes"
    <*> listField o "alternatives"
    <*> optField o "card"
    <*> pure (if flexible then flex else flex{flBatching = (flBatching flex){btAllowed = False}})

instance ToJSON Demand where
  toJSON d =
    object
      [ "id" .= dmId d
      , "display_name" .= dmDisplayName d
      , "recurrence" .= dmRecurrence d
      , "day_of_month" .= dmDayOfMonth d
      , "time_of_day" .= dmTimeOfDay d
      , "weekday" .= dmWeekday d
      , "amount" .= dmAmount d
      , "merchant" .= dmMerchant d
      , "category" .= dmCategory d
      , "channel" .= dmChannel d
      , "geography" .= dmGeography d
      , "attributes" .= dmAttributes d
      , "alternatives" .= dmAlternatives d
      , "card" .= dmCard d
      , "flexibility" .= dmFlexibility d
      ]

data Scenario = Scenario
  { snVersion :: Int
  , snId :: Maybe Text
  , snDescription :: Maybe Text
  , snHorizon :: Horizon
  , snWarmupMonths :: Int
  -- ^ Months generated before the horizon so that previous-month metrics of
  -- the first analysed month come from realistic spending. Default 1.
  , snPostingLagDays :: Int
  -- ^ Days between a generated purchase and its posted date. Default 2.
  , snPriorMetrics :: Map MetricId (Map MonthKey Money)
  , snFxQuotes :: [FxQuote]
  , snFeeMode :: FeeMode
  , snCardAnniversary :: Maybe Day
  , snCardsOwned :: [CardId]
  , snCardsConsidered :: [CardId]
  , snDemands :: [Demand]
  }
  deriving stock (Eq, Show)

instance FromJSON Scenario where
  parseJSON =
    strictObject
      "scenario"
      ["scenario_version", "id", "description", "horizon", "warmup_months", "posting_lag_days", "prior_metrics", "fx_quotes", "fee_mode", "card_anniversary", "cards_owned", "cards_considered", "fixed_demands", "flexible_demands"]
      $ \o -> do
        fixed <- optFieldDefault o "fixed_demands" []
        flexible <- optFieldDefault o "flexible_demands" []
        fixedD <- mapM (parseDemand False) (fixed :: [Value])
        flexD <- mapM (parseDemand True) (flexible :: [Value])
        Scenario
          <$> field o "scenario_version"
          <*> optField o "id"
          <*> optField o "description"
          <*> field o "horizon"
          <*> optFieldDefault o "warmup_months" 1
          <*> optFieldDefault o "posting_lag_days" 2
          <*> optFieldDefault o "prior_metrics" Map.empty
          <*> listField o "fx_quotes"
          <*> optFieldDefault o "fee_mode" AcquisitionMode
          <*> optField o "card_anniversary"
          <*> listField o "cards_owned"
          <*> listField o "cards_considered"
          <*> pure (fixedD <> flexD)

instance ToJSON Scenario where
  toJSON s =
    object
      [ "scenario_version" .= snVersion s
      , "id" .= snId s
      , "description" .= snDescription s
      , "horizon" .= snHorizon s
      , "warmup_months" .= snWarmupMonths s
      , "posting_lag_days" .= snPostingLagDays s
      , "prior_metrics" .= snPriorMetrics s
      , "fx_quotes" .= snFxQuotes s
      , "fee_mode" .= snFeeMode s
      , "card_anniversary" .= snCardAnniversary s
      , "cards_owned" .= snCardsOwned s
      , "cards_considered" .= snCardsConsidered s
      , "fixed_demands" .= [d | d <- snDemands s, not (btAllowed (flBatching (dmFlexibility d)))]
      , "flexible_demands" .= [d | d <- snDemands s, btAllowed (flBatching (dmFlexibility d))]
      ]
