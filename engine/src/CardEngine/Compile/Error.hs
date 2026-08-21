-- | Typed, actionable compile errors (ARCHITECTURE.md §23). Never bare strings.
module CardEngine.Compile.Error
  ( SpecPath (..)
  , renderSpecPath
  , (/.)
  , CompileError (..)
  , CompileErrorKind (..)
  , errorCode
  , errorMessage
  , TierProblem (..)
  , mkError
  ) where

import CardEngine.Surface.Json (UnresolvedReason (..))
import CardEngine.Types.Ids
import CardEngine.Types.Money (Currency, Money, Rate)
import Data.Aeson (ToJSON (..), object, (.=))
import Data.Text (Text)
import Data.Text qualified as T

-- | Location inside a Surface spec, using ids rather than indices so that
-- messages stay meaningful when lists are reordered.
newtype SpecPath = SpecPath [Text]
  deriving stock (Eq, Ord, Show)

infixl 5 /.

(/.) :: SpecPath -> Text -> SpecPath
SpecPath xs /. x = SpecPath (xs <> [x])

renderSpecPath :: SpecPath -> Text
renderSpecPath (SpecPath xs) = T.intercalate "." xs

instance ToJSON SpecPath where
  toJSON = toJSON . renderSpecPath

data TierProblem
  = TiersEmpty
  | TiersNotAscending
  | TiersOverlap
  | TiersGap
  | TiersNotOpenEnded
  | TierNegativeValue
  deriving stock (Eq, Show)

instance ToJSON TierProblem where
  toJSON = \case
    TiersEmpty -> "empty"
    TiersNotAscending -> "not_ascending"
    TiersOverlap -> "overlap"
    TiersGap -> "gap"
    TiersNotOpenEnded -> "not_open_ended"
    TierNegativeValue -> "negative_value"

data CompileError = CompileError
  { cePath :: SpecPath
  , ceKind :: CompileErrorKind
  }
  deriving stock (Eq, Show)

mkError :: SpecPath -> CompileErrorKind -> CompileError
mkError = CompileError

data CompileErrorKind
  = -- structural
    SurfaceParseError Text
  | UnsupportedDslVersion Int Int
  | DuplicateIdentifier Text
  | -- references
    UnknownPoolReference PoolId
  | UnknownSpendMetric MetricId
  | UnknownMerchantGroupReference MerchantGroupId
  | UnknownRuleReference RuleId
  | UnknownSourceReference SourceId
  | UnknownPointsReference PointsId
  | -- semantics
    CurrencyMismatchError Currency Currency
  | InvalidPercentage Rate
  | NegativeLimit Money
  | NonPositiveCount Int
  | InvalidTiers TierProblem
  | MissingSelectionPolicy
  | DuplicateCountLimitPeriod Text
  | DuplicateSpendCapPeriod Text
  | MissingDateBasisForChronologicalRule
  | ConflictingSelectionPolicies RuleId
  | HighestRewardWithPeriodTotalAccrual RuleId
  | HighestRewardWithSpendCap RuleId
  | MissingMetricDateBasis
  | ConflictingMetricDateBasis
  | AmbiguousPoolAllocation PoolId [RuleId]
  | PoolCurrencyMismatch PoolId Currency Currency
  | MissingFeeValue
  | ConflictingFeeValue
  | ExclusiveWithSelf RuleId
  | ExclusiveWithoutStackable RuleId
  | FeeWaiverNotApplicable
  | UnsupportedRefundSemantics Text
  | -- unresolved
    UnresolvedSourceValue UnresolvedReason
  | -- assumptions
    AssumptionDoesNotApply Text
  deriving stock (Eq, Show)

errorCode :: CompileErrorKind -> Text
errorCode = \case
  SurfaceParseError{} -> "surface_parse_error"
  UnsupportedDslVersion{} -> "unsupported_dsl_version"
  DuplicateIdentifier{} -> "duplicate_identifier"
  UnknownPoolReference{} -> "unknown_pool_reference"
  UnknownSpendMetric{} -> "unknown_spend_metric"
  UnknownMerchantGroupReference{} -> "unknown_merchant_group"
  UnknownRuleReference{} -> "unknown_rule_reference"
  UnknownSourceReference{} -> "unknown_source_reference"
  UnknownPointsReference{} -> "unknown_points_reference"
  CurrencyMismatchError{} -> "currency_mismatch"
  InvalidPercentage{} -> "invalid_percentage"
  NegativeLimit{} -> "negative_limit"
  NonPositiveCount{} -> "non_positive_count"
  InvalidTiers{} -> "invalid_tiers"
  MissingSelectionPolicy -> "missing_selection_policy"
  DuplicateCountLimitPeriod{} -> "duplicate_count_limit_period"
  DuplicateSpendCapPeriod{} -> "duplicate_spend_cap_period"
  MissingDateBasisForChronologicalRule -> "missing_date_basis_for_chronological_rule"
  ConflictingSelectionPolicies{} -> "conflicting_selection_policies"
  HighestRewardWithPeriodTotalAccrual{} -> "highest_reward_with_period_total_accrual"
  HighestRewardWithSpendCap{} -> "highest_reward_with_spend_cap"
  MissingMetricDateBasis -> "missing_metric_date_basis"
  ConflictingMetricDateBasis -> "conflicting_metric_date_basis"
  AmbiguousPoolAllocation{} -> "ambiguous_pool_allocation"
  PoolCurrencyMismatch{} -> "pool_currency_mismatch"
  MissingFeeValue -> "missing_fee_value"
  ConflictingFeeValue -> "conflicting_fee_value"
  ExclusiveWithSelf{} -> "exclusive_with_self"
  ExclusiveWithoutStackable{} -> "exclusive_with_without_stackable"
  FeeWaiverNotApplicable -> "fee_waiver_not_applicable"
  UnsupportedRefundSemantics{} -> "unsupported_refund_semantics"
  UnresolvedSourceValue{} -> "unresolved_source_value"
  AssumptionDoesNotApply{} -> "assumption_does_not_apply"

errorMessage :: CompileErrorKind -> Text
errorMessage = \case
  SurfaceParseError t -> t
  UnsupportedDslVersion f s -> "dsl_version " <> tshow f <> " is not supported (engine supports " <> tshow s <> ")"
  DuplicateIdentifier i -> "duplicate identifier " <> i
  UnknownPoolReference p -> "unknown pool " <> unPoolId p
  UnknownSpendMetric m -> "unknown spend metric " <> unMetricId m
  UnknownMerchantGroupReference g -> "unknown merchant group " <> unMerchantGroupId g
  UnknownRuleReference r -> "unknown rule " <> unRuleId r
  UnknownSourceReference s -> "unknown source " <> unSourceId s
  UnknownPointsReference p -> "unknown points programme " <> unPointsId p
  CurrencyMismatchError ex ac -> "expected " <> tshow ex <> " but found " <> tshow ac
  InvalidPercentage r -> "percentage must be between 0 and 1, got " <> tshow r
  NegativeLimit m -> "limit must not be negative: " <> tshow m
  NonPositiveCount c -> "count must be positive: " <> tshow c
  InvalidTiers p -> "invalid tiers: " <> tshow p
  MissingSelectionPolicy -> "a transaction-count limit requires an explicit selection policy"
  DuplicateCountLimitPeriod per -> "several count limits use the same period " <> per
  DuplicateSpendCapPeriod per -> "several per_period_transaction_amount caps use the same period " <> per
  MissingDateBasisForChronologicalRule -> "count-limit selection requires the card's date_basis to be known (ordering and daily buckets are date-based)"
  ConflictingSelectionPolicies r -> "benefit " <> unRuleId r <> " names two different ranked selection policies across its count limits; no joint ranking is defined (decision 0021)"
  HighestRewardWithPeriodTotalAccrual r -> "benefit " <> unRuleId r <> " combines highest_reward selection with period_total accrual, whose per-transaction reward depends on the settlement order (decision 0021)"
  HighestRewardWithSpendCap r -> "benefit " <> unRuleId r <> " combines highest_reward selection with a per_period_transaction_amount cap, whose per-transaction reward depends on the settlement order (decision 0024)"
  MissingMetricDateBasis -> "spend metric needs date_basis or both domestic_date_basis and overseas_date_basis"
  ConflictingMetricDateBasis -> "spend metric must use either date_basis or the domestic/overseas pair, not both"
  PoolCurrencyMismatch p pc rc -> "pool " <> unPoolId p <> " is in " <> tshow pc <> " but a consuming rule pays in " <> tshow rc
  AmbiguousPoolAllocation p rs -> "pool " <> unPoolId p <> " is consumed by several rules (" <> T.intercalate ", " (map unRuleId rs) <> ") but has no allocation policy"
  MissingFeeValue -> "fee needs an amount (annual_fee, fixed_fee) or a rate (foreign fees)"
  ConflictingFeeValue -> "fee must not specify both amount and rate"
  ExclusiveWithSelf r -> "benefit " <> unRuleId r <> " cannot be exclusive with itself"
  ExclusiveWithoutStackable r -> "benefit " <> unRuleId r <> " uses exclusive_with, which requires benefit_stacking: stackable (exclusive_first_rewarded already prevents stacking)"
  FeeWaiverNotApplicable -> "waived_when applies only to rate-based fees (foreign_brand_fee, issuer_foreign_service_fee)"
  UnsupportedRefundSemantics d -> d
  UnresolvedSourceValue r -> "unresolved: " <> urReason r
  AssumptionDoesNotApply d -> d
  where
    tshow :: Show a => a -> Text
    tshow = T.pack . show

instance ToJSON CompileError where
  toJSON (CompileError path kind) =
    object $
      ["code" .= errorCode kind, "path" .= path, "message" .= errorMessage kind] <> extra
    where
      extra = case kind of
        UnresolvedSourceValue r -> ["candidates" .= urCandidates r]
        AmbiguousPoolAllocation _ rs -> ["consumers" .= rs]
        InvalidTiers p -> ["problem" .= p]
        _ -> []
