-- | Identifier newtypes. Keeping each id in its own type prevents accidental
-- cross-wiring (e.g. passing a pool id where a rule id is expected).
module CardEngine.Types.Ids
  ( CardId (..)
  , RuleId (..)
  , PoolId (..)
  , MetricId (..)
  , MerchantGroupId (..)
  , MerchantId (..)
  , MerchantCategory (..)
  , TransactionAttribute (..)
  , TransactionId (..)
  , ReversalId (..)
  , SourceId (..)
  , FeeId (..)
  , PointsId (..)
  ) where

import Data.Aeson (FromJSON, FromJSONKey, ToJSON, ToJSONKey)
import Data.Text (Text)

newtype CardId = CardId {unCardId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype RuleId = RuleId {unRuleId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype PoolId = PoolId {unPoolId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype MetricId = MetricId {unMetricId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype MerchantGroupId = MerchantGroupId {unMerchantGroupId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype MerchantId = MerchantId {unMerchantId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

-- | Issuer-facing merchant category (업종). Open text on purpose: issuer
-- taxonomies belong in card programs, not in engine code.
newtype MerchantCategory = MerchantCategory {unMerchantCategory :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

-- | Free-form transaction attribute (e.g. @recurring@, @installment@).
newtype TransactionAttribute = TransactionAttribute {unTransactionAttribute :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype TransactionId = TransactionId {unTransactionId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype ReversalId = ReversalId {unReversalId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype SourceId = SourceId {unSourceId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

newtype FeeId = FeeId {unFeeId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)

-- | A card's point / mileage programme (e.g. 마이신한포인트, 대한항공 마일리지).
newtype PointsId = PointsId {unPointsId :: Text}
  deriving stock (Show)
  deriving newtype (Eq, Ord, FromJSON, ToJSON, FromJSONKey, ToJSONKey)
