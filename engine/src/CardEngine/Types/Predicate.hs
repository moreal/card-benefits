-- | Closed, composable transaction eligibility language (ARCHITECTURE.md §12).
module CardEngine.Types.Predicate
  ( TxPredicate (..)
  , MerchantGroups (..)
  , lookupMerchantGroup
  , PredicateError (..)
  , evalPredicate
  , predicateReferences
  , predicateMoney
  ) where

import CardEngine.Types.Ids
import CardEngine.Types.Money (CurrencyMismatch, Money, compareMoney)
import CardEngine.Types.Transaction
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, withObject, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (Parser)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)

data TxPredicate
  = MerchantIn MerchantGroupId
  | MerchantIs MerchantId
  | CategoryIs MerchantCategory
  | GeographyIs TransactionGeography
  | ChannelIs PaymentChannel
  | -- | Compared against the billed amount.
    AmountAtLeast Money
  | HasAttribute TransactionAttribute
  | AllOf [TxPredicate]
  | AnyOf [TxPredicate]
  | Not TxPredicate
  deriving stock (Eq, Show)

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
evalPredicate :: MerchantGroups -> TxPredicate -> Transaction -> Either PredicateError Bool
evalPredicate groups p t = case p of
  MerchantIn g -> case lookupMerchantGroup g groups of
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
  AllOf ps -> and <$> traverse (\q -> evalPredicate groups q t) ps
  AnyOf ps -> or <$> traverse (\q -> evalPredicate groups q t) ps
  Not q -> not <$> evalPredicate groups q t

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
        "all_of" -> AllOf <$> parseJSON v
        "any_of" -> AnyOf <$> parseJSON v
        "not" -> Not <$> parseJSON v
        other -> fail ("unknown predicate key: " <> show other)
