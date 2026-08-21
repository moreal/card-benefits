-- | Core Program: the closed, typed, normalised, executable card model
-- (ARCHITECTURE.md §7.2). Only produced by the compiler.
module CardEngine.Core.Program
  ( CoreProgram (..)
  , ProgramVersion (..)
  , ReversalPolicy (..)
  , SpendMetric (..)
  , metricDateBasis
  , Tier (..)
  , PoolCapacity (..)
  , capacityExpr
  , PoolAllocationPolicy (..)
  , BenefitPool (..)
  , poolCurrency
  , Reward (..)
  , RateTier (..)
  , rateForAmount
  , PointsPerUnit (..)
  , RewardKind (..)
  , rewardKind
  , rewardCurrency
  , PointsDefinition (..)
  , CountLimit (..)
  , CountSpec (..)
  , CountTier (..)
  , countForMetrics
  , PeriodCap (..)
  , SpendCap (..)
  , SpendCapMax (..)
  , spendMaxFor
  , Gate (..)
  , BenefitRule (..)
  , CostKind (..)
  , CardCost (..)
  , AppliedAssumption (..)
  , lookupRule
  , poolConsumers
  ) where

import CardEngine.Compile.Error (SpecPath)
import CardEngine.Core.Expr
import CardEngine.Surface.Json (UnresolvedReason)
import CardEngine.Surface.Types
  ( Accrual (..)
  , BenefitStacking
  , RefundPolicy
  , ReversalHandling
  , SelectionPolicy
  , UnmodeledClause
  )
import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate (MerchantGroups (..), TxPredicate)
import CardEngine.Types.Provenance
import CardEngine.Types.Time
import CardEngine.Types.Transaction (TransactionGeography (..))
import Data.Aeson (ToJSON (..), Value, object, (.=))
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Time (Day)

-- | Identifies exactly which semantics produced a result (ARCHITECTURE.md §25, §48).
data ProgramVersion = ProgramVersion
  { pvSurfaceDslVersion :: Int
  , pvCompilerVersion :: Text
  , pvCoreSemanticsVersion :: Int
  , pvSourceSnapshotIds :: [SourceId]
  , pvSpecHash :: Text
  -- ^ SHA-256 of the canonical JSON of the Surface spec this program was
  -- compiled from; doubles as the card program version.
  , pvEffectiveFrom :: Maybe Day
  , pvEffectiveUntil :: Maybe Day
  }
  deriving stock (Eq, Show)

instance ToJSON ProgramVersion where
  toJSON v =
    object
      [ "surface_dsl_version" .= pvSurfaceDslVersion v
      , "compiler_version" .= pvCompilerVersion v
      , "core_semantics_version" .= pvCoreSemanticsVersion v
      , "source_snapshot_ids" .= pvSourceSnapshotIds v
      , "card_program_version" .= pvSpecHash v
      , "effective_from" .= pvEffectiveFrom v
      , "effective_until" .= pvEffectiveUntil v
      ]

-- | 'Nothing' = the source does not specify; such reversals are refused at
-- evaluation time.
data ReversalPolicy = ReversalPolicy
  { rpSamePeriod :: Maybe ReversalHandling
  , rpLaterPeriod :: Maybe ReversalHandling
  }
  deriving stock (Eq, Show)

instance ToJSON ReversalPolicy where
  toJSON p = object ["same_period" .= rpSamePeriod p, "later_period" .= rpLaterPeriod p]

data SpendMetric = SpendMetric
  { metricId :: MetricId
  , metricDisplayName :: Maybe Text
  , metricWindow :: Window
  , metricDomesticBasis :: DateBasis
  , metricOverseasBasis :: DateBasis
  , metricPredicate :: TxPredicate
  -- ^ include AND NOT exclude, already normalised.
  , metricRefundPolicy :: Maybe RefundPolicy
  , metricProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

-- | Date basis for a transaction under this metric. Unknown geography uses
-- the domestic basis (documented engine behaviour).
metricDateBasis :: SpendMetric -> TransactionGeography -> DateBasis
metricDateBasis m = \case
  Domestic -> metricDomesticBasis m
  Overseas -> metricOverseasBasis m
  UnknownGeography -> metricDomesticBasis m

instance ToJSON SpendMetric where
  toJSON m =
    object
      [ "id" .= metricId m
      , "display_name" .= metricDisplayName m
      , "window" .= metricWindow m
      , "domestic_date_basis" .= metricDomesticBasis m
      , "overseas_date_basis" .= metricOverseasBasis m
      , "predicate" .= metricPredicate m
      , "refund_policy" .= metricRefundPolicy m
      , "provenance" .= metricProvenance m
      ]

data Tier = Tier
  { tierMinInclusive :: Money
  , tierMaxExclusive :: Maybe Money
  , tierValue :: Money
  }
  deriving stock (Eq, Show)

instance ToJSON Tier where
  toJSON t = object ["min_inclusive" .= tierMinInclusive t, "max_exclusive" .= tierMaxExclusive t, "value" .= tierValue t]

data PoolCapacity
  = FixedCapacity Money
  | -- | Tiers are validated ascending, contiguous, and open-ended. Metric
    -- values below the first tier yield zero capacity.
    TieredCapacity MetricId [Tier]
  deriving stock (Eq, Show)

instance ToJSON PoolCapacity where
  toJSON = \case
    FixedCapacity m -> object ["fixed" .= m]
    TieredCapacity metric tiers -> object ["tiered" .= object ["metric" .= metric, "tiers" .= tiers]]

-- | Lower a capacity into the typed expression language.
capacityExpr :: Currency -> PoolCapacity -> Expr Money
capacityExpr cur = \case
  FixedCapacity m -> MoneyLiteral m
  TieredCapacity metric tiers -> foldr step (MoneyLiteral (zeroMoney cur)) tiers
    where
      -- tiers ascend, so test from the highest tier downwards
      step t rest = IfThenElse (GreaterEqual (MetricValue metric) (MoneyLiteral (tierMinInclusive t))) (tierExpr t rest) rest
      tierExpr t rest = case tierMaxExclusive t of
        Nothing -> MoneyLiteral (tierValue t)
        Just hi -> IfThenElse (GreaterEqual (MetricValue metric) (MoneyLiteral hi)) rest (MoneyLiteral (tierValue t))

-- | Currency a pool's capacity is denominated in (billing currency or points).
poolCurrency :: BenefitPool -> Currency
poolCurrency pool = case bpCapacity pool of
  FixedCapacity m -> moneyCurrency m
  TieredCapacity _ (t : _) -> moneyCurrency (tierValue t)
  TieredCapacity _ [] -> KRW

data PoolAllocationPolicy
  = ByTransactionChronology
  | ByRulePriority [RuleId]
  deriving stock (Eq, Show)

instance ToJSON PoolAllocationPolicy where
  toJSON = \case
    ByTransactionChronology -> "by_transaction_chronology"
    ByRulePriority rs -> object ["by_rule_priority" .= rs]

data BenefitPool = BenefitPool
  { bpId :: PoolId
  , bpDisplayName :: Maybe Text
  , bpPeriod :: Period
  , bpCapacity :: PoolCapacity
  , bpAllocation :: PoolAllocationPolicy
  , bpProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance ToJSON BenefitPool where
  toJSON p =
    object
      [ "id" .= bpId p
      , "display_name" .= bpDisplayName p
      , "period" .= bpPeriod p
      , "capacity" .= bpCapacity p
      , "allocation" .= bpAllocation p
      , "provenance" .= bpProvenance p
      ]

data PointsPerUnit = PointsPerUnit
  { ppuPoints :: PointsId
  , ppuUnit :: Money
  , ppuPointsPerUnit :: Integer
  , ppuAccrual :: Accrual
  , ppuRounding :: Rounding
  }
  deriving stock (Eq, Show)

instance ToJSON PointsPerUnit where
  toJSON p = object ["points" .= ppuPoints p, "unit" .= ppuUnit p, "points_per_unit" .= ppuPointsPerUnit p, "accrual" .= ppuAccrual p, "rounding" .= ppuRounding p]

-- | Rate for transactions in [min, max) of the billed amount. Validated
-- ascending, contiguous and open-ended; amounts below the first tier earn 0.
data RateTier = RateTier
  { rtMinInclusive :: Money
  , rtMaxExclusive :: Maybe Money
  , rtRate :: Rate
  }
  deriving stock (Eq, Show)

instance ToJSON RateTier where
  toJSON t = object ["min_inclusive" .= rtMinInclusive t, "max_exclusive" .= rtMaxExclusive t, "rate" .= rtRate t]

-- | The rate that applies to a billed amount (or, for by-metric rewards, to
-- a metric value — both are moneys in tier space), or zero below the first
-- tier.
rateForAmount :: [RateTier] -> Money -> Rate
rateForAmount tiers m = case [rtRate t | t <- tiers, moneyMinorUnits m >= moneyMinorUnits (rtMinInclusive t), maybe True ((moneyMinorUnits m <) . moneyMinorUnits) (rtMaxExclusive t)] of
  (r : _) -> r
  [] -> Rate 0

data Reward
  = PercentageOff Rate
  | PercentageOffByAmount [RateTier]
  | -- | Rate picked by the current value of a spend metric (전월실적 구간별
    -- 적립률, decision 0024). Tiers live in metric space; a metric value
    -- below the first tier earns 0.
    PercentageOffByMetric MetricId [RateTier]
  | FixedDiscount Money
  | FixedCashback Money
  | PointsRate PointsId Rate
  | PointsRateByAmount PointsId [RateTier]
  | PointsRateByMetric PointsId MetricId [RateTier]
  | FixedPoints PointsId Integer
  | PointsPerUnitReward PointsPerUnit
  deriving stock (Eq, Show)

instance ToJSON Reward where
  toJSON = \case
    PercentageOff r -> object ["percentage_off" .= r]
    PercentageOffByAmount ts -> object ["percentage_off_by_amount" .= ts]
    PercentageOffByMetric mid ts -> object ["percentage_off_by_metric" .= object ["metric" .= mid, "tiers" .= ts]]
    FixedDiscount m -> object ["fixed_discount" .= m]
    FixedCashback m -> object ["fixed_cashback" .= m]
    PointsRate pid r -> object ["points_rate" .= object ["points" .= pid, "rate" .= r]]
    PointsRateByAmount pid ts -> object ["points_rate_by_amount" .= object ["points" .= pid, "tiers" .= ts]]
    PointsRateByMetric pid mid ts -> object ["points_rate_by_metric" .= object ["points" .= pid, "metric" .= mid, "tiers" .= ts]]
    FixedPoints pid n -> object ["fixed_points" .= object ["points" .= pid, "amount" .= n]]
    PointsPerUnitReward p -> object ["points_per_unit" .= p]

data RewardKind = Discount | Cashback | PointsKind PointsId
  deriving stock (Eq, Ord, Show)

instance ToJSON RewardKind where
  toJSON = \case
    Discount -> "discount"
    Cashback -> "cashback"
    PointsKind pid -> object ["points" .= pid]

rewardKind :: Reward -> RewardKind
rewardKind = \case
  PercentageOff _ -> Discount
  PercentageOffByAmount _ -> Discount
  PercentageOffByMetric _ _ -> Discount
  FixedDiscount _ -> Discount
  FixedCashback _ -> Cashback
  PointsRate pid _ -> PointsKind pid
  PointsRateByAmount pid _ -> PointsKind pid
  PointsRateByMetric pid _ _ -> PointsKind pid
  FixedPoints pid _ -> PointsKind pid
  PointsPerUnitReward p -> PointsKind (ppuPoints p)

-- | Currency the reward is paid in: the billing currency for money rewards,
-- the programme's points currency otherwise.
rewardCurrency :: Currency -> Reward -> Currency
rewardCurrency billing r = case rewardKind r of
  PointsKind pid -> Points pid
  _ -> billing

-- | A points programme with the value of one point in the billing currency.
data PointsDefinition = PointsDefinition
  { pdId :: PointsId
  , pdDisplayName :: Maybe Text
  , pdValuePerPoint :: Money
  , pdProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance ToJSON PointsDefinition where
  toJSON p = object ["id" .= pdId p, "display_name" .= pdDisplayName p, "value_per_point" .= pdValuePerPoint p, "provenance" .= pdProvenance p]

data CountTier = CountTier
  { ctMinInclusive :: Money
  , ctMaxExclusive :: Maybe Money
  , ctCount :: Int
  }
  deriving stock (Eq, Show)

instance ToJSON CountTier where
  toJSON t = object ["min_inclusive" .= ctMinInclusive t, "max_exclusive" .= ctMaxExclusive t, "count" .= ctCount t]

-- | A count, fixed or by spend-metric bracket (below the first bracket: 0).
data CountSpec
  = FixedCount Int
  | TieredCount MetricId [CountTier]
  deriving stock (Eq, Show)

instance ToJSON CountSpec where
  toJSON = \case
    FixedCount n -> toJSON n
    TieredCount m ts -> object ["tiered" .= object ["metric" .= m, "tiers" .= ts]]

-- | Resolve a count spec against the period's metric values.
countForMetrics :: Map MetricId Money -> CountSpec -> Int
countForMetrics metrics = \case
  FixedCount n -> n
  TieredCount mid tiers -> case Map.lookup mid metrics of
    Nothing -> 0
    Just v -> case [ctCount t | t <- tiers, moneyMinorUnits v >= moneyMinorUnits (ctMinInclusive t), maybe True ((moneyMinorUnits v <) . moneyMinorUnits) (ctMaxExclusive t)] of
      (n : _) -> n
      [] -> 0

data CountLimit = CountLimit
  { clPeriod :: Period
  , clMaxCount :: CountSpec
  , clSelection :: SelectionPolicy
  }
  deriving stock (Eq, Show)

instance ToJSON CountLimit where
  toJSON c = object ["period" .= clPeriod c, "max_count" .= clMaxCount c, "selection" .= clSelection c]

data PeriodCap = PeriodCap
  { pcPeriod :: Period
  , pcMax :: Money
  }
  deriving stock (Eq, Show)

instance ToJSON PeriodCap where
  toJSON c = object ["period" .= pcPeriod c, "max" .= pcMax c]

-- | Per-period cap on the eligible transaction amount a rule rewards
-- (decision 0024); the maximum may follow a spend metric's tiers, like
-- pool capacity (decision 0026: 전월 실적 구간에 따른 월 할인제공 이용금액).
data SpendCap = SpendCap
  { scPeriod :: Period
  , scMax :: SpendCapMax
  }
  deriving stock (Eq, Show)

data SpendCapMax
  = FixedSpendMax Money
  | -- | Tiers validated ascending, contiguous, open-ended; a metric value
    -- below the first tier caps the eligible amount at zero.
    TieredSpendMax MetricId [Tier]
  deriving stock (Eq, Show)

instance ToJSON SpendCap where
  toJSON c = object ["period" .= scPeriod c, "max" .= scMax c]

instance ToJSON SpendCapMax where
  toJSON = \case
    FixedSpendMax m -> toJSON m
    TieredSpendMax metric tiers -> object ["tiered" .= object ["metric" .= metric, "tiers" .= tiers]]

-- | The cap amount in force for the period's metric values (minor units).
spendMaxFor :: Map MetricId Money -> SpendCapMax -> Integer
spendMaxFor metrics = \case
  FixedSpendMax m -> moneyMinorUnits m
  TieredSpendMax mid tiers ->
    case Map.lookup mid metrics of
      Nothing -> 0
      Just v ->
        case [tierValue t | t <- tiers, inTier v t] of
          (m : _) -> moneyMinorUnits m
          [] -> 0
  where
    inTier v t =
      moneyMinorUnits v >= moneyMinorUnits (tierMinInclusive t)
        && maybe True ((moneyMinorUnits v <) . moneyMinorUnits) (tierMaxExclusive t)

data Gate = MetricAtLeast MetricId Money
  deriving stock (Eq, Show)

instance ToJSON Gate where
  toJSON (MetricAtLeast m amt) = object ["metric_at_least" .= object ["metric" .= m, "amount" .= amt]]

data BenefitRule = BenefitRule
  { brId :: RuleId
  , brDisplayName :: Maybe Text
  , brPredicate :: TxPredicate
  , brReward :: Reward
  , brRounding :: Rounding
  , brPerTransactionCap :: Maybe Money
  , brPeriodCap :: Maybe PeriodCap
  , brSpendCaps :: [SpendCap]
  -- ^ Caps on the eligible *transaction amount* the rule rewards per period
  -- (결제금액 기준 월 10만원 한도, decision 0024; metric-tiered and daily
  -- variants, decision 0026). The crossing transaction is rewarded on the
  -- remaining eligible amount (partial fill); with several caps the binding
  -- one clamps.
  , brCountLimits :: [CountLimit]
  -- ^ Zero or more count limits over different periods (e.g. daily and
  -- monthly). Every limit must have room for a transaction to be rewarded.
  , brGate :: Maybe Gate
  , brPool :: Maybe PoolId
  , brExclusiveWith :: [RuleId]
  -- ^ Rules this one must not stack with on one transaction (symmetric
  -- closure, computed by the compiler). Only consulted under 'Stackable'.
  , brProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance ToJSON BenefitRule where
  toJSON r =
    object $
      (case brSpendCaps r of [] -> []; caps -> ["spend_caps" .= caps])
        <> [ "id" .= brId r
           , "display_name" .= brDisplayName r
           , "when" .= brPredicate r
           , "reward" .= brReward r
           , "rounding" .= brRounding r
           , "per_transaction_cap" .= brPerTransactionCap r
           , "period_cap" .= brPeriodCap r
           , "count_limits" .= brCountLimits r
           , "gate" .= brGate r
           , "pool" .= brPool r
           , "exclusive_with" .= brExclusiveWith r
           , "provenance" .= brProvenance r
           ]

data CostKind
  = AnnualFee Money
  | ForeignBrandFee Rate TxPredicate
  | IssuerForeignServiceFee Rate TxPredicate
  | FixedFee Money
  deriving stock (Eq, Show)

instance ToJSON CostKind where
  toJSON = \case
    AnnualFee m -> object ["kind" .= ("annual_fee" :: Text), "amount" .= m]
    ForeignBrandFee r p -> object ["kind" .= ("foreign_brand_fee" :: Text), "rate" .= r, "applies_to" .= p]
    IssuerForeignServiceFee r p -> object ["kind" .= ("issuer_foreign_service_fee" :: Text), "rate" .= r, "applies_to" .= p]
    FixedFee m -> object ["kind" .= ("fixed_fee" :: Text), "amount" .= m]

data CardCost = CardCost
  { ccId :: FeeId
  , ccDisplayName :: Maybe Text
  , ccKind :: CostKind
  , ccWaivedWhen :: Maybe Gate
  -- ^ Rate-based fees only: the fee is waived on transactions of a period
  -- whose metric meets the gate (e.g. 전월 국내 40만원 이상 → 해외 수수료 면제).
  , ccProvenance :: [Provenance]
  }
  deriving stock (Eq, Show)

instance ToJSON CardCost where
  toJSON c = object ["id" .= ccId c, "display_name" .= ccDisplayName c, "cost" .= ccKind c, "waived_when" .= ccWaivedWhen c, "provenance" .= ccProvenance c]

-- | An assumption the caller supplied for an unresolved value. Echoed in
-- every trace produced from the program (ARCHITECTURE.md §24).
data AppliedAssumption = AppliedAssumption
  { aaPath :: SpecPath
  , aaValue :: Value
  , aaReplaces :: UnresolvedReason
  , aaNote :: Maybe Text
  }
  deriving stock (Eq, Show)

instance ToJSON AppliedAssumption where
  toJSON a = object ["path" .= aaPath a, "value" .= aaValue a, "replaces" .= aaReplaces a, "note" .= aaNote a]

data CoreProgram = CoreProgram
  { cpCardId :: CardId
  , cpDisplayName :: Text
  , cpIssuer :: Maybe Text
  , cpBillingCurrency :: Currency
  , cpTimezone :: TimeZoneOffset
  , cpDateBasis :: DateBasis
  -- ^ Date basis for period bucketing and chronological ordering of
  -- benefit rules.
  , cpDateBasisExplicit :: Bool
  -- ^ Whether the source (or an assumption) stated the date basis, or the
  -- engine default was used. Chronological rules require 'True'.
  , cpStacking :: BenefitStacking
  , cpReversalPolicy :: ReversalPolicy
  , cpPoints :: Map PointsId PointsDefinition
  , cpMerchantGroups :: MerchantGroups
  , cpMetrics :: Map MetricId SpendMetric
  , cpPools :: Map PoolId BenefitPool
  , cpRules :: [BenefitRule]
  -- ^ Declaration order is significant (stacking, tie-breaks).
  , cpFees :: [CardCost]
  , cpSources :: [SourceRef]
  , cpUnmodeledClauses :: [UnmodeledClause]
  , cpAssumptions :: [AppliedAssumption]
  , cpStatus :: VerificationStatus
  , cpVersion :: ProgramVersion
  }
  deriving stock (Eq, Show)

instance ToJSON CoreProgram where
  toJSON p =
    object
      [ "card_id" .= cpCardId p
      , "display_name" .= cpDisplayName p
      , "issuer" .= cpIssuer p
      , "billing_currency" .= cpBillingCurrency p
      , "timezone" .= cpTimezone p
      , "date_basis" .= cpDateBasis p
      , "date_basis_explicit" .= cpDateBasisExplicit p
      , "benefit_stacking" .= cpStacking p
      , "reversal_policy" .= cpReversalPolicy p
      , "points" .= Map.elems (cpPoints p)
      , "merchant_groups" .= [object ["id" .= g, "members" .= members] | (g, members) <- Map.toList (unMerchantGroups (cpMerchantGroups p))]
      , "spend_metrics" .= Map.elems (cpMetrics p)
      , "benefit_pools" .= Map.elems (cpPools p)
      , "benefits" .= cpRules p
      , "fees" .= cpFees p
      , "sources" .= cpSources p
      , "unmodeled_clauses" .= cpUnmodeledClauses p
      , "assumptions" .= cpAssumptions p
      , "verification_status" .= cpStatus p
      , "version" .= cpVersion p
      ]

lookupRule :: RuleId -> CoreProgram -> Maybe BenefitRule
lookupRule rid p = lookup rid [(brId r, r) | r <- cpRules p]

-- | Rules consuming a pool, in declaration order.
poolConsumers :: PoolId -> CoreProgram -> [BenefitRule]
poolConsumers pid p = [r | r <- cpRules p, brPool r == Just pid]
