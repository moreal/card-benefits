-- | Surface DSL abstract syntax (ARCHITECTURE.md §7.1).
--
-- The Surface DSL is the authoring / extraction format: JSON or YAML, verbose,
-- versioned, able to carry provenance and unresolved values. It is data, never
-- code, and compiles into the closed Core Program.
module CardEngine.Surface.Types
  ( SurfaceCard (..)
  , CardMeta (..)
  , BenefitStacking (..)
  , ReversalHandling (..)
  , SurfaceReversalPolicy (..)
  , SurfaceMerchantGroup (..)
  , SurfaceMetric (..)
  , RefundPolicy (..)
  , SurfacePool (..)
  , SurfaceCapacity (..)
  , SurfaceTier (..)
  , SurfaceAllocation (..)
  , SurfaceBenefit (..)
  , SurfaceReward (..)
  , SurfaceRateTier (..)
  , SurfacePointsPerUnit (..)
  , Accrual (..)
  , SurfacePoints (..)
  , SurfaceLimits (..)
  , SurfaceSpendCap (..)
  , SurfaceSpendCapMax (..)
  , SurfacePeriodCap (..)
  , SurfaceCountLimit (..)
  , SurfaceCountSpec (..)
  , SurfaceCountTier (..)
  , SelectionPolicy (..)
  , SurfaceRequirement (..)
  , SurfaceFee (..)
  , FeeKind (..)
  , UnmodeledClause (..)
  ) where

import CardEngine.Surface.Json
import CardEngine.Types.Ids
import CardEngine.Types.Money (Currency (..), Money, Rate, Rounding (..))
import CardEngine.Types.Predicate (TxPredicate)
import CardEngine.Types.Provenance (Provenance, SourceRef)
import CardEngine.Types.Time (DateBasis, Period, TimeZoneOffset, Window, kstOffset)
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (typeMismatch)
import Data.Text (Text)
import Data.Time (Day)

-- ---------------------------------------------------------------------------
-- Card

data SurfaceCard = SurfaceCard
  { scDslVersion :: Int
  , scCard :: CardMeta
  , scSources :: [SourceRef]
  , scMerchantGroups :: [SurfaceMerchantGroup]
  , scSpendMetrics :: [SurfaceMetric]
  , scBenefitPools :: [SurfacePool]
  , scBenefits :: [SurfaceBenefit]
  , scFees :: [SurfaceFee]
  , scUnmodeledClauses :: [UnmodeledClause]
  , scNotes :: Maybe Text
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceCard where
  parseJSON =
    strictObject
      "card spec"
      ["dsl_version", "card", "sources", "merchant_groups", "spend_metrics", "benefit_pools", "benefits", "fees", "unmodeled_clauses", "notes"]
      $ \o ->
        SurfaceCard
          <$> field o "dsl_version"
          <*> field o "card"
          <*> listField o "sources"
          <*> listField o "merchant_groups"
          <*> listField o "spend_metrics"
          <*> listField o "benefit_pools"
          <*> listField o "benefits"
          <*> listField o "fees"
          <*> listField o "unmodeled_clauses"
          <*> optField o "notes"

instance ToJSON SurfaceCard where
  toJSON c =
    object
      [ "dsl_version" .= scDslVersion c
      , "card" .= scCard c
      , "sources" .= scSources c
      , "merchant_groups" .= scMerchantGroups c
      , "spend_metrics" .= scSpendMetrics c
      , "benefit_pools" .= scBenefitPools c
      , "benefits" .= scBenefits c
      , "fees" .= scFees c
      , "unmodeled_clauses" .= scUnmodeledClauses c
      , "notes" .= scNotes c
      ]

-- | Whether one transaction may be rewarded by several rules.
data BenefitStacking
  = -- | The first rule (declaration order) that grants a positive reward wins.
    ExclusiveFirstRewarded
  | Stackable
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON BenefitStacking where
  toJSON = \case
    ExclusiveFirstRewarded -> "exclusive_first_rewarded"
    Stackable -> "stackable"

instance FromJSON BenefitStacking where
  parseJSON = \case
    String "exclusive_first_rewarded" -> pure ExclusiveFirstRewarded
    String "stackable" -> pure Stackable
    v -> typeMismatch "BenefitStacking (exclusive_first_rewarded | stackable)" v

-- | How a reversal of a rewarded purchase is handled.
data ReversalHandling
  = -- | Treat the purchase as if it never happened: counts, caps and pools
    -- of the original period are restored.
    RestoreOriginalPeriod
  | -- | The original reward stands; an equal negative adjustment is booked in
    -- the period of the reversal.
    ClawbackInReversalPeriod
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON ReversalHandling where
  toJSON = \case
    RestoreOriginalPeriod -> "restore_original_period"
    ClawbackInReversalPeriod -> "clawback_in_reversal_period"

instance FromJSON ReversalHandling where
  parseJSON = \case
    String "restore_original_period" -> pure RestoreOriginalPeriod
    String "clawback_in_reversal_period" -> pure ClawbackInReversalPeriod
    v -> typeMismatch "ReversalHandling (restore_original_period | clawback_in_reversal_period)" v

-- | Reversal handling split by whether the reversal lands in the same period
-- as the purchase. A missing component means the source does not specify
-- it: such reversals are refused at evaluation time, never guessed.
data SurfaceReversalPolicy = SurfaceReversalPolicy
  { srpSamePeriod :: Maybe (Resolved ReversalHandling)
  , srpLaterPeriod :: Maybe (Resolved ReversalHandling)
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceReversalPolicy where
  parseJSON = strictObject "reversal_policy" ["same_period", "later_period"] $ \o ->
    SurfaceReversalPolicy <$> optResolvedField o "same_period" <*> optResolvedField o "later_period"

instance ToJSON SurfaceReversalPolicy where
  toJSON p = object ["same_period" .= srpSamePeriod p, "later_period" .= srpLaterPeriod p]

data CardMeta = CardMeta
  { cmId :: CardId
  , cmDisplayName :: Text
  , cmIssuer :: Maybe Text
  , cmBillingCurrency :: Currency
  , cmTimezone :: TimeZoneOffset
  , cmDateBasis :: Maybe (Resolved DateBasis)
  -- ^ Date basis for period bucketing and chronological ordering of
  -- benefit rules. Optional; chronological rules require it to be known.
  , cmBenefitStacking :: Maybe (Resolved BenefitStacking)
  , cmReversalPolicy :: Maybe SurfaceReversalPolicy
  , cmPoints :: [SurfacePoints]
  -- ^ Point / mileage programmes the card can earn into.
  , cmEffectiveFrom :: Maybe Day
  -- ^ Terms validity window of this program version (ARCHITECTURE.md §25).
  , cmEffectiveUntil :: Maybe Day
  , cmProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON CardMeta where
  parseJSON =
    strictObject
      "card"
      ["id", "display_name", "issuer", "billing_currency", "timezone", "date_basis", "benefit_stacking", "reversal_policy", "points", "effective_from", "effective_until", "provenance"]
      $ \o ->
        CardMeta
          <$> field o "id"
          <*> field o "display_name"
          <*> optField o "issuer"
          <*> optFieldDefault o "billing_currency" KRW
          <*> optFieldDefault o "timezone" kstOffset
          <*> optResolvedField o "date_basis"
          <*> optResolvedField o "benefit_stacking"
          <*> optField o "reversal_policy"
          <*> listField o "points"
          <*> optField o "effective_from"
          <*> optField o "effective_until"
          <*> listField o "provenance"

instance ToJSON CardMeta where
  toJSON m =
    object
      [ "id" .= cmId m
      , "display_name" .= cmDisplayName m
      , "issuer" .= cmIssuer m
      , "billing_currency" .= cmBillingCurrency m
      , "timezone" .= cmTimezone m
      , "date_basis" .= cmDateBasis m
      , "benefit_stacking" .= cmBenefitStacking m
      , "reversal_policy" .= cmReversalPolicy m
      , "points" .= cmPoints m
      , "effective_from" .= cmEffectiveFrom m
      , "effective_until" .= cmEffectiveUntil m
      , "provenance" .= cmProvenance m
      ]

-- | A points programme: its id (used as currency @POINTS:<id>@) and the value
-- of one point in the billing currency — a card fact when the issuer states
-- it (1 마이신한포인트 = ₩1), otherwise unresolved and supplied as an
-- assumption (e.g. the value the user attaches to an airline mile).
data SurfacePoints = SurfacePoints
  { spoId :: PointsId
  , spoDisplayName :: Maybe Text
  , spoValuePerPoint :: Resolved Money
  , spoProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfacePoints where
  parseJSON = strictObject "points" ["id", "display_name", "value_per_point", "provenance"] $ \o ->
    SurfacePoints <$> field o "id" <*> optField o "display_name" <*> resolvedField o "value_per_point" <*> listField o "provenance"

instance ToJSON SurfacePoints where
  toJSON p = object ["id" .= spoId p, "display_name" .= spoDisplayName p, "value_per_point" .= spoValuePerPoint p, "provenance" .= spoProvenance p]

-- ---------------------------------------------------------------------------
-- Merchant groups

data SurfaceMerchantGroup = SurfaceMerchantGroup
  { smgId :: MerchantGroupId
  , smgDisplayName :: Maybe Text
  , smgMembers :: [MerchantId]
  , smgProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceMerchantGroup where
  parseJSON = strictObject "merchant_group" ["id", "display_name", "members", "provenance"] $ \o ->
    SurfaceMerchantGroup <$> field o "id" <*> optField o "display_name" <*> field o "members" <*> listField o "provenance"

instance ToJSON SurfaceMerchantGroup where
  toJSON g = object ["id" .= smgId g, "display_name" .= smgDisplayName g, "members" .= smgMembers g, "provenance" .= smgProvenance g]

-- ---------------------------------------------------------------------------
-- Spend metrics

-- | How reversed purchases affect a spend metric.
data RefundPolicy
  = -- | A reversed purchase never counted (removed from its original period).
    RemoveFromOriginalPeriod
  | -- | The purchase counts in its period; the reversal subtracts in its own.
    SubtractInRefundPeriod
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON RefundPolicy where
  toJSON = \case
    RemoveFromOriginalPeriod -> "remove_from_original_period"
    SubtractInRefundPeriod -> "subtract_in_refund_period"

instance FromJSON RefundPolicy where
  parseJSON = \case
    String "remove_from_original_period" -> pure RemoveFromOriginalPeriod
    String "subtract_in_refund_period" -> pure SubtractInRefundPeriod
    v -> typeMismatch "RefundPolicy (remove_from_original_period | subtract_in_refund_period)" v

data SurfaceMetric = SurfaceMetric
  { smId :: MetricId
  , smDisplayName :: Maybe Text
  , smWindow :: Resolved Window
  , smDateBasis :: Maybe (Resolved DateBasis)
  -- ^ Single date basis for all transactions ...
  , smDomesticDateBasis :: Maybe (Resolved DateBasis)
  -- ^ ... or split by processing geography.
  , smOverseasDateBasis :: Maybe (Resolved DateBasis)
  , smInclude :: Maybe TxPredicate
  , smExclude :: Maybe TxPredicate
  , smRefundPolicy :: Maybe (Resolved RefundPolicy)
  -- ^ Absent = source does not specify; cross-period reversals are refused.
  , smProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceMetric where
  parseJSON =
    strictObject
      "spend_metric"
      ["id", "display_name", "window", "date_basis", "domestic_date_basis", "overseas_date_basis", "include", "exclude", "refund_policy", "provenance"]
      $ \o ->
        SurfaceMetric
          <$> field o "id"
          <*> optField o "display_name"
          <*> resolvedField o "window"
          <*> optResolvedField o "date_basis"
          <*> optResolvedField o "domestic_date_basis"
          <*> optResolvedField o "overseas_date_basis"
          <*> optField o "include"
          <*> optField o "exclude"
          <*> optResolvedField o "refund_policy"
          <*> listField o "provenance"

instance ToJSON SurfaceMetric where
  toJSON m =
    object
      [ "id" .= smId m
      , "display_name" .= smDisplayName m
      , "window" .= smWindow m
      , "date_basis" .= smDateBasis m
      , "domestic_date_basis" .= smDomesticDateBasis m
      , "overseas_date_basis" .= smOverseasDateBasis m
      , "include" .= smInclude m
      , "exclude" .= smExclude m
      , "refund_policy" .= smRefundPolicy m
      , "provenance" .= smProvenance m
      ]

-- ---------------------------------------------------------------------------
-- Benefit pools

data SurfaceTier = SurfaceTier
  { stMinInclusive :: Money
  , stMaxExclusive :: Maybe Money
  , stValue :: Money
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceTier where
  parseJSON = strictObject "tier" ["min_inclusive", "max_exclusive", "value"] $ \o ->
    SurfaceTier <$> field o "min_inclusive" <*> optField o "max_exclusive" <*> field o "value"

instance ToJSON SurfaceTier where
  toJSON t = object ["min_inclusive" .= stMinInclusive t, "max_exclusive" .= stMaxExclusive t, "value" .= stValue t]

data SurfaceCapacity
  = CapacityFixed Money
  | CapacityTiered MetricId [SurfaceTier]
  deriving stock (Eq, Show)

instance FromJSON SurfaceCapacity where
  parseJSON = strictObject "capacity" ["fixed", "tiered"] $ \o ->
    case (KM.lookup "fixed" o, KM.lookup "tiered" o) of
      (Just f, Nothing) -> CapacityFixed <$> parseJSON f
      (Nothing, Just t) -> flip (strictObject "tiered" ["metric", "tiers"]) t $ \to ->
        CapacityTiered <$> field to "metric" <*> field to "tiers"
      _ -> fail "capacity must have exactly one of: fixed, tiered"

instance ToJSON SurfaceCapacity where
  toJSON = \case
    CapacityFixed m -> object ["fixed" .= m]
    CapacityTiered metric tiers -> object ["tiered" .= object ["metric" .= metric, "tiers" .= tiers]]

data SurfaceAllocation
  = AllocByTransactionChronology
  | AllocByRulePriority [RuleId]
  deriving stock (Eq, Show)

instance FromJSON SurfaceAllocation where
  parseJSON = \case
    String "by_transaction_chronology" -> pure AllocByTransactionChronology
    v@(Object _) -> flip (strictObject "allocation" ["by_rule_priority"]) v $ \o ->
      AllocByRulePriority <$> field o "by_rule_priority"
    v -> typeMismatch "allocation (by_transaction_chronology | {by_rule_priority: [...]})" v

instance ToJSON SurfaceAllocation where
  toJSON = \case
    AllocByTransactionChronology -> "by_transaction_chronology"
    AllocByRulePriority ids -> object ["by_rule_priority" .= ids]

data SurfacePool = SurfacePool
  { spId :: PoolId
  , spDisplayName :: Maybe Text
  , spPeriod :: Period
  , spCapacity :: Resolved SurfaceCapacity
  , spAllocation :: Maybe (Resolved SurfaceAllocation)
  -- ^ Required whenever more than one rule consumes the pool.
  , spProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfacePool where
  parseJSON = strictObject "benefit_pool" ["id", "display_name", "period", "capacity", "allocation", "provenance"] $ \o ->
    SurfacePool
      <$> field o "id"
      <*> optField o "display_name"
      <*> field o "period"
      <*> resolvedField o "capacity"
      <*> optResolvedField o "allocation"
      <*> listField o "provenance"

instance ToJSON SurfacePool where
  toJSON p =
    object
      [ "id" .= spId p
      , "display_name" .= spDisplayName p
      , "period" .= spPeriod p
      , "capacity" .= spCapacity p
      , "allocation" .= spAllocation p
      , "provenance" .= spProvenance p
      ]

-- ---------------------------------------------------------------------------
-- Benefits

-- | How unit-based point accrual is computed: per transaction, or on the
-- period's running total of eligible amounts (Air One: "결제월 총 청구금액을
-- 1천원으로 나눈 후 반올림").
data Accrual = PerTransaction | PeriodTotal
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON Accrual where
  toJSON = \case
    PerTransaction -> "per_transaction"
    PeriodTotal -> "period_total"

instance FromJSON Accrual where
  parseJSON = \case
    String "per_transaction" -> pure PerTransaction
    String "period_total" -> pure PeriodTotal
    v -> typeMismatch "accrual (per_transaction | period_total)" v

-- | @N points per unit of billed amount@ (1천원당 1마일, 2만원당 1천P).
data SurfacePointsPerUnit = SurfacePointsPerUnit
  { sppPoints :: PointsId
  , sppUnit :: Money
  , sppPointsPerUnit :: Integer
  , sppAccrual :: Accrual
  , sppRounding :: Rounding
  }
  deriving stock (Eq, Show)

instance FromJSON SurfacePointsPerUnit where
  parseJSON = strictObject "points_per_unit" ["points", "unit", "points_per_unit", "accrual", "rounding"] $ \o ->
    SurfacePointsPerUnit
      <$> field o "points"
      <*> field o "unit"
      <*> field o "points_per_unit"
      <*> optFieldDefault o "accrual" PerTransaction
      <*> optFieldDefault o "rounding" RoundDown

instance ToJSON SurfacePointsPerUnit where
  toJSON p = object ["points" .= sppPoints p, "unit" .= sppUnit p, "points_per_unit" .= sppPointsPerUnit p, "accrual" .= sppAccrual p, "rounding" .= sppRounding p]

-- | A rate that applies to transactions whose billed amount is in
-- [min_inclusive, max_exclusive) — "건당 결제금액별 0.5~3%".
data SurfaceRateTier = SurfaceRateTier
  { srtMinInclusive :: Money
  , srtMaxExclusive :: Maybe Money
  , srtRate :: Rate
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceRateTier where
  parseJSON = strictObject "rate tier" ["min_inclusive", "max_exclusive", "rate"] $ \o ->
    SurfaceRateTier <$> field o "min_inclusive" <*> optField o "max_exclusive" <*> field o "rate"

instance ToJSON SurfaceRateTier where
  toJSON t = object ["min_inclusive" .= srtMinInclusive t, "max_exclusive" .= srtMaxExclusive t, "rate" .= srtRate t]

data SurfaceReward
  = RewardPercentageOff Rate
  | -- | Percentage that depends on the transaction amount bracket.
    RewardPercentageOffByAmount [SurfaceRateTier]
  | -- | Percentage that depends on a spend metric bracket (전월실적 구간별
    -- 할인율, decision 0024). Tier bounds are metric-space amounts.
    RewardPercentageOffByMetric MetricId [SurfaceRateTier]
  | RewardFixedDiscount Money
  | RewardFixedCashback Money
  | -- | Points at a rate of the billed amount (0.5% 마이신한포인트).
    RewardPointsRate PointsId Rate
  | RewardPointsRateByAmount PointsId [SurfaceRateTier]
  | -- | Points rate that depends on a spend metric bracket (전월실적 구간별
    -- 적립률, decision 0024).
    RewardPointsRateByMetric PointsId MetricId [SurfaceRateTier]
  | -- | A fixed number of points per rewarded transaction.
    RewardFixedPoints PointsId Integer
  | RewardPointsPerUnit SurfacePointsPerUnit
  deriving stock (Eq, Show)

rewardKeys :: [KM.Key]
rewardKeys = ["percentage_off", "percentage_off_by_amount", "percentage_off_by_metric", "fixed_discount", "fixed_cashback", "points_rate", "points_rate_by_amount", "points_rate_by_metric", "fixed_points", "points_per_unit"]

-- | Exactly one reward kind. (Rounding is a sibling key handled by the
-- benefit parser, so an assumption value can be just the reward.)
instance FromJSON SurfaceReward where
  parseJSON = strictObject "reward" rewardKeys $ \ro -> do
    let kinds = [k | k <- rewardKeys, KM.member k ro]
    case kinds of
      ["percentage_off"] -> RewardPercentageOff <$> field ro "percentage_off"
      ["percentage_off_by_amount"] -> RewardPercentageOffByAmount <$> field ro "percentage_off_by_amount"
      ["percentage_off_by_metric"] -> do
        v <- field ro "percentage_off_by_metric"
        flip (strictObject "percentage_off_by_metric" ["metric", "tiers"]) v $ \po -> RewardPercentageOffByMetric <$> field po "metric" <*> field po "tiers"
      ["fixed_discount"] -> RewardFixedDiscount <$> field ro "fixed_discount"
      ["fixed_cashback"] -> RewardFixedCashback <$> field ro "fixed_cashback"
      ["points_rate"] -> do
        v <- field ro "points_rate"
        flip (strictObject "points_rate" ["points", "rate"]) v $ \po -> RewardPointsRate <$> field po "points" <*> field po "rate"
      ["points_rate_by_amount"] -> do
        v <- field ro "points_rate_by_amount"
        flip (strictObject "points_rate_by_amount" ["points", "tiers"]) v $ \po -> RewardPointsRateByAmount <$> field po "points" <*> field po "tiers"
      ["points_rate_by_metric"] -> do
        v <- field ro "points_rate_by_metric"
        flip (strictObject "points_rate_by_metric" ["points", "metric", "tiers"]) v $ \po -> RewardPointsRateByMetric <$> field po "points" <*> field po "metric" <*> field po "tiers"
      ["fixed_points"] -> do
        v <- field ro "fixed_points"
        flip (strictObject "fixed_points" ["points", "amount"]) v $ \po -> RewardFixedPoints <$> field po "points" <*> field po "amount"
      ["points_per_unit"] -> RewardPointsPerUnit <$> field ro "points_per_unit"
      [] -> fail ("reward must specify one of: " <> show (map Key.toText rewardKeys))
      _ -> fail ("reward must specify exactly one kind, got " <> show (map Key.toText kinds))

instance ToJSON SurfaceReward where
  toJSON = \case
    RewardPercentageOff rate -> object ["percentage_off" .= rate]
    RewardPercentageOffByAmount tiers -> object ["percentage_off_by_amount" .= tiers]
    RewardPercentageOffByMetric mid tiers -> object ["percentage_off_by_metric" .= object ["metric" .= mid, "tiers" .= tiers]]
    RewardFixedDiscount m -> object ["fixed_discount" .= m]
    RewardFixedCashback m -> object ["fixed_cashback" .= m]
    RewardPointsRate pid rate -> object ["points_rate" .= object ["points" .= pid, "rate" .= rate]]
    RewardPointsRateByAmount pid tiers -> object ["points_rate_by_amount" .= object ["points" .= pid, "tiers" .= tiers]]
    RewardPointsRateByMetric pid mid tiers -> object ["points_rate_by_metric" .= object ["points" .= pid, "metric" .= mid, "tiers" .= tiers]]
    RewardFixedPoints pid n -> object ["fixed_points" .= object ["points" .= pid, "amount" .= n]]
    RewardPointsPerUnit ppu -> object ["points_per_unit" .= ppu]

data SelectionPolicy
  = Chronological
  | HighestTransactionAmount
  | HighestReward
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON SelectionPolicy where
  toJSON = \case
    Chronological -> "chronological"
    HighestTransactionAmount -> "highest_transaction_amount"
    HighestReward -> "highest_reward"

instance FromJSON SelectionPolicy where
  parseJSON = \case
    String "chronological" -> pure Chronological
    String "highest_transaction_amount" -> pure HighestTransactionAmount
    String "highest_reward" -> pure HighestReward
    v -> typeMismatch "SelectionPolicy (chronological | highest_transaction_amount | highest_reward)" v

-- | A count that depends on a spend metric bracket (Point Plan: 전월 40만원
-- 미만 2회 / 이상 5회).
data SurfaceCountTier = SurfaceCountTier
  { sctMinInclusive :: Money
  , sctMaxExclusive :: Maybe Money
  , sctCount :: Int
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceCountTier where
  parseJSON = strictObject "count tier" ["min_inclusive", "max_exclusive", "count"] $ \o ->
    SurfaceCountTier <$> field o "min_inclusive" <*> optField o "max_exclusive" <*> field o "count"

instance ToJSON SurfaceCountTier where
  toJSON t = object ["min_inclusive" .= sctMinInclusive t, "max_exclusive" .= sctMaxExclusive t, "count" .= sctCount t]

data SurfaceCountSpec
  = CountFixed Int
  | CountTiered MetricId [SurfaceCountTier]
  deriving stock (Eq, Show)

instance FromJSON SurfaceCountSpec where
  parseJSON = \case
    Number n -> CountFixed <$> parseJSON (Number n)
    v@(Object _) -> flip (strictObject "max_count" ["tiered"]) v $ \o -> do
      t <- field o "tiered"
      flip (strictObject "tiered" ["metric", "tiers"]) t $ \to -> CountTiered <$> field to "metric" <*> field to "tiers"
    v -> typeMismatch "max_count (integer or {tiered: {metric, tiers}})" v

instance ToJSON SurfaceCountSpec where
  toJSON = \case
    CountFixed n -> toJSON n
    CountTiered m ts -> object ["tiered" .= object ["metric" .= m, "tiers" .= ts]]

data SurfaceCountLimit = SurfaceCountLimit
  { sclPeriod :: Period
  , sclMaxCount :: Resolved SurfaceCountSpec
  , sclSelection :: Maybe (Resolved SelectionPolicy)
  -- ^ Optional at parse time so that a missing policy is a typed compile
  -- error ('MissingSelectionPolicy') rather than a parse failure. It is
  -- never defaulted.
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceCountLimit where
  parseJSON = strictObject "eligible_transactions" ["period", "max_count", "selection"] $ \o ->
    SurfaceCountLimit <$> field o "period" <*> resolvedField o "max_count" <*> optResolvedField o "selection"

instance ToJSON SurfaceCountLimit where
  toJSON c = object ["period" .= sclPeriod c, "max_count" .= sclMaxCount c, "selection" .= sclSelection c]

data SurfacePeriodCap = SurfacePeriodCap
  { spcPeriod :: Period
  , spcMax :: Resolved Money
  }
  deriving stock (Eq, Show)

instance FromJSON SurfacePeriodCap where
  parseJSON = strictObject "per_period_reward" ["period", "max"] $ \o ->
    SurfacePeriodCap <$> field o "period" <*> resolvedField o "max"

instance ToJSON SurfacePeriodCap where
  toJSON c = object ["period" .= spcPeriod c, "max" .= spcMax c]

-- | Cap on the eligible transaction amount a rule rewards per period
-- (결제금액 기준 월 10만원 한도, decision 0024). The crossing transaction is
-- rewarded on the remaining eligible amount. The maximum is a fixed amount
-- or metric tiers (전월 실적 구간별 월 할인제공 이용금액, decision 0026).
data SurfaceSpendCap = SurfaceSpendCap
  { sscPeriod :: Period
  , sscMax :: Resolved SurfaceSpendCapMax
  }
  deriving stock (Eq, Show)

data SurfaceSpendCapMax
  = SurfaceSpendMaxFixed Money
  | SurfaceSpendMaxTiered MetricId [SurfaceTier]
  deriving stock (Eq, Show)

instance FromJSON SurfaceSpendCap where
  parseJSON = strictObject "per_period_transaction_amount" ["period", "max"] $ \o ->
    SurfaceSpendCap <$> field o "period" <*> resolvedField o "max"

instance FromJSON SurfaceSpendCapMax where
  parseJSON v@(Object o)
    | KM.member "tiered" o = flip (strictObject "max" ["tiered"]) v $ \mo -> do
        t <- field mo "tiered"
        flip (strictObject "tiered" ["metric", "tiers"]) t $ \to ->
          SurfaceSpendMaxTiered <$> field to "metric" <*> field to "tiers"
  parseJSON v = SurfaceSpendMaxFixed <$> parseJSON v

instance ToJSON SurfaceSpendCapMax where
  toJSON = \case
    SurfaceSpendMaxFixed m -> toJSON m
    SurfaceSpendMaxTiered metric tiers -> object ["tiered" .= object ["metric" .= metric, "tiers" .= tiers]]

instance ToJSON SurfaceSpendCap where
  toJSON c = object ["period" .= sscPeriod c, "max" .= sscMax c]

data SurfaceLimits = SurfaceLimits
  { slPerTransactionReward :: Maybe (Resolved Money)
  , slPerPeriodReward :: Maybe SurfacePeriodCap
  , slPerPeriodTransactionAmount :: [SurfaceSpendCap]
  -- ^ One or several spend caps over different periods (월 20만 + 일 10만).
  , slEligibleTransactions :: [SurfaceCountLimit]
  -- ^ One or several count limits (e.g. "일 1회, 월 5회"): a single object or a list.
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceLimits where
  parseJSON = strictObject "limits" ["per_transaction_reward", "per_period_reward", "per_period_transaction_amount", "eligible_transactions"] $ \o -> do
    et <- optField o "eligible_transactions"
    limits <- case et of
      Nothing -> pure []
      Just v@(Object _) -> (: []) <$> parseJSON v
      Just v@(Array _) -> parseJSON v
      Just v -> typeMismatch "eligible_transactions (object or list)" v
    spendCaps <- case KM.lookup "per_period_transaction_amount" o of
      Nothing -> pure []
      Just v@(Object _) -> (: []) <$> parseJSON v
      Just v@(Array _) -> parseJSON v
      Just v -> typeMismatch "per_period_transaction_amount (object or list)" v
    SurfaceLimits
      <$> optResolvedField o "per_transaction_reward"
      <*> optField o "per_period_reward"
      <*> pure spendCaps
      <*> pure limits

instance ToJSON SurfaceLimits where
  toJSON l =
    object $
      [ "per_transaction_reward" .= slPerTransactionReward l
      , "per_period_reward" .= slPerPeriodReward l
      , "eligible_transactions" .= case slEligibleTransactions l of
          [single] -> toJSON single
          many -> toJSON many
      ]
        -- only when present, so pre-0024 specs keep their canonical hash
        <> case slPerPeriodTransactionAmount l of
          [] -> []
          [single] -> ["per_period_transaction_amount" .= single]
          many -> ["per_period_transaction_amount" .= many]

-- | Gate on a spend metric (e.g. previous-month spend >= 300,000).
data SurfaceRequirement = RequireMetricAtLeast MetricId (Resolved Money)
  deriving stock (Eq, Show)

instance FromJSON SurfaceRequirement where
  parseJSON = strictObject "requires" ["metric_at_least"] $ \o -> do
    inner <- field o "metric_at_least"
    flip (strictObject "metric_at_least" ["metric", "amount"]) inner $ \m ->
      RequireMetricAtLeast <$> field m "metric" <*> resolvedField m "amount"

instance ToJSON SurfaceRequirement where
  toJSON (RequireMetricAtLeast m amt) = object ["metric_at_least" .= object ["metric" .= m, "amount" .= amt]]

data SurfaceBenefit = SurfaceBenefit
  { sbId :: RuleId
  , sbDisplayName :: Maybe Text
  , sbWhen :: TxPredicate
  , sbReward :: Resolved SurfaceReward
  , sbRounding :: Maybe Rounding
  , sbLimits :: Maybe SurfaceLimits
  , sbRequires :: Maybe SurfaceRequirement
  , sbConsumesPool :: Maybe PoolId
  , sbExclusiveWith :: [RuleId]
  -- ^ Benefits this one must not stack with on a single transaction, under
  -- card-level @benefit_stacking: stackable@ (e.g. KB Pay 할인은 통신/구독
  -- 할인과 중복 적용 불가). Symmetric; the compiler closes the relation.
  , sbProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceBenefit where
  parseJSON =
    strictObject
      "benefit"
      ["id", "display_name", "when", "reward", "limits", "requires", "consumes_pool", "exclusive_with", "provenance"]
      $ \o -> do
        rewardV <- field o "reward"
        (reward, rounding) <- parseReward rewardV
        SurfaceBenefit
          <$> field o "id"
          <*> optField o "display_name"
          <*> field o "when"
          <*> pure reward
          <*> pure rounding
          <*> optField o "limits"
          <*> optField o "requires"
          <*> optField o "consumes_pool"
          <*> listField o "exclusive_with"
          <*> listField o "provenance"
    where
      parseReward v@(Object o)
        | KM.member unresolvedKey o = do
            r <- parseJSON v
            case r of
              Unresolved u -> pure (Unresolved u, Nothing)
              Resolved (_ :: Value) -> fail "reward: unresolved marker must be the only key"
        | otherwise = do
            rounding <- optField o "rounding"
            reward <- parseJSON (Object (KM.delete "rounding" o))
            pure (Resolved reward, rounding)
      parseReward v = typeMismatch "reward" v

instance ToJSON SurfaceBenefit where
  toJSON b =
    object
      [ "id" .= sbId b
      , "display_name" .= sbDisplayName b
      , "when" .= sbWhen b
      , "reward" .= rewardJson
      , "limits" .= sbLimits b
      , "requires" .= sbRequires b
      , "consumes_pool" .= sbConsumesPool b
      , "exclusive_with" .= sbExclusiveWith b
      , "provenance" .= sbProvenance b
      ]
    where
      rewardJson = case (sbReward b, sbRounding b) of
        (Unresolved u, _) -> toJSON u
        (Resolved r, Nothing) -> toJSON r
        (Resolved r, Just rd) -> case toJSON r of
          Object o -> Object (KM.insert "rounding" (toJSON rd) o)
          other -> other

-- ---------------------------------------------------------------------------
-- Fees

data FeeKind
  = FeeAnnual
  | FeeForeignBrand
  | FeeIssuerForeignService
  | FeeFixed
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON FeeKind where
  toJSON = \case
    FeeAnnual -> "annual_fee"
    FeeForeignBrand -> "foreign_brand_fee"
    FeeIssuerForeignService -> "issuer_foreign_service_fee"
    FeeFixed -> "fixed_fee"

instance FromJSON FeeKind where
  parseJSON = \case
    String "annual_fee" -> pure FeeAnnual
    String "foreign_brand_fee" -> pure FeeForeignBrand
    String "issuer_foreign_service_fee" -> pure FeeIssuerForeignService
    String "fixed_fee" -> pure FeeFixed
    v -> typeMismatch "FeeKind (annual_fee | foreign_brand_fee | issuer_foreign_service_fee | fixed_fee)" v

data SurfaceFee = SurfaceFee
  { sfId :: FeeId
  , sfDisplayName :: Maybe Text
  , sfKind :: FeeKind
  , sfAmount :: Maybe (Resolved Money)
  -- ^ For 'FeeAnnual' / 'FeeFixed'.
  , sfRate :: Maybe (Resolved Rate)
  -- ^ For rate-based fees.
  , sfAppliesTo :: Maybe TxPredicate
  -- ^ Which transactions a rate-based fee applies to (default: overseas).
  , sfWaivedWhen :: Maybe SurfaceRequirement
  -- ^ Condition under which a rate-based fee is waived per transaction
  -- (e.g. SOL트래블: 전월 국내 이용금액 40만원 이상이면 해외 수수료 면제).
  , sfProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON SurfaceFee where
  parseJSON = strictObject "fee" ["id", "display_name", "kind", "amount", "rate", "applies_to", "waived_when", "provenance"] $ \o ->
    SurfaceFee
      <$> field o "id"
      <*> optField o "display_name"
      <*> field o "kind"
      <*> optResolvedField o "amount"
      <*> optResolvedField o "rate"
      <*> optField o "applies_to"
      <*> optField o "waived_when"
      <*> listField o "provenance"

instance ToJSON SurfaceFee where
  toJSON f =
    object
      [ "id" .= sfId f
      , "display_name" .= sfDisplayName f
      , "kind" .= sfKind f
      , "amount" .= sfAmount f
      , "rate" .= sfRate f
      , "applies_to" .= sfAppliesTo f
      , "waived_when" .= sfWaivedWhen f
      , "provenance" .= sfProvenance f
      ]

-- ---------------------------------------------------------------------------
-- Unmodeled clauses

-- | A source clause deliberately not modelled. Listing it keeps the omission
-- explicit (ARCHITECTURE.md §52) and visible in the UI.
data UnmodeledClause = UnmodeledClause
  { ucId :: Text
  , ucSummary :: Text
  , ucProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance FromJSON UnmodeledClause where
  parseJSON = strictObject "unmodeled_clause" ["id", "summary", "provenance"] $ \o ->
    UnmodeledClause <$> field o "id" <*> field o "summary" <*> listField o "provenance"

instance ToJSON UnmodeledClause where
  toJSON c = object ["id" .= ucId c, "summary" .= ucSummary c, "provenance" .= ucProvenance c]
