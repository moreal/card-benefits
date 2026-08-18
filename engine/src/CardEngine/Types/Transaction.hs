-- | Transactions and their deterministic ordering (ARCHITECTURE.md §9).
module CardEngine.Types.Transaction
  ( Merchant (..)
  , PaymentChannel (..)
  , TransactionGeography (..)
  , Transaction (..)
  , dateFor
  , OrderingKey (..)
  , MissingDate (..)
  , orderingKey
  , sortTransactions
  ) where

import CardEngine.Types.Ids
import CardEngine.Types.Money (Money)
import CardEngine.Types.Time (DateBasis (..), Instant)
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
import Data.Aeson.Types (typeMismatch)
import Data.List (sortOn)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Traversable (for)

-- | Merchant as seen by the card issuer. Only the id participates in
-- predicates; the display name is informational.
data Merchant = Merchant
  { merchantId :: MerchantId
  , merchantDisplayName :: Maybe Text
  }
  deriving stock (Eq, Ord, Show)

instance ToJSON Merchant where
  toJSON (Merchant mid Nothing) = toJSON mid
  toJSON (Merchant mid (Just name)) = object ["id" .= mid, "display_name" .= name]

instance FromJSON Merchant where
  parseJSON (String s) = pure (Merchant (MerchantId s) Nothing)
  parseJSON v@(Object _) = flip (withObject "Merchant") v $ \o ->
    Merchant <$> o .: "id" <*> o .:? "display_name"
  parseJSON v = typeMismatch "Merchant" v

-- | Payment channel matters because some benefits apply only to direct
-- merchant billing (e.g. not app-store or Pay-wallet billing).
data PaymentChannel
  = DirectCard
  | AppStore
  | GooglePlay
  | NaverPay
  | KakaoPay
  | OtherChannel Text
  deriving stock (Eq, Ord, Show)

channelText :: PaymentChannel -> Text
channelText = \case
  DirectCard -> "direct_card"
  AppStore -> "app_store"
  GooglePlay -> "google_play"
  NaverPay -> "naver_pay"
  KakaoPay -> "kakao_pay"
  OtherChannel t -> t

parseChannel :: Text -> PaymentChannel
parseChannel = \case
  "direct_card" -> DirectCard
  "app_store" -> AppStore
  "google_play" -> GooglePlay
  "naver_pay" -> NaverPay
  "kakao_pay" -> KakaoPay
  other -> OtherChannel other

instance ToJSON PaymentChannel where
  toJSON = String . channelText

instance FromJSON PaymentChannel where
  parseJSON (String s)
    | T.null (T.strip s) = fail "payment channel must not be empty"
    | otherwise = pure (parseChannel s)
  parseJSON v = typeMismatch "PaymentChannel" v

-- | Card-processing geography, not user location: a domestic PG billing an
-- overseas web shop is 'Domestic'.
data TransactionGeography
  = Domestic
  | Overseas
  | UnknownGeography
  deriving stock (Eq, Ord, Show, Enum, Bounded)

instance ToJSON TransactionGeography where
  toJSON = \case
    Domestic -> "domestic"
    Overseas -> "overseas"
    UnknownGeography -> "unknown"

instance FromJSON TransactionGeography where
  parseJSON = \case
    String "domestic" -> pure Domestic
    String "overseas" -> pure Overseas
    String "unknown" -> pure UnknownGeography
    v -> typeMismatch "TransactionGeography (domestic | overseas | unknown)" v

data Transaction = Transaction
  { txId :: TransactionId
  , txOccurredAt :: Instant
  , txPostedAt :: Maybe Instant
  , txSettledAt :: Maybe Instant
  , txMerchant :: Merchant
  , txCategory :: Maybe MerchantCategory
  , txOriginalAmount :: Money
  -- ^ Amount in the merchant's price currency.
  , txBilledAmount :: Money
  -- ^ Amount billed by the card issuer (in the card's billing currency).
  , txChannel :: PaymentChannel
  , txGeography :: TransactionGeography
  , txAttributes :: Set TransactionAttribute
  }
  deriving stock (Eq, Show)

instance ToJSON Transaction where
  toJSON t =
    object
      [ "id" .= txId t
      , "occurred_at" .= txOccurredAt t
      , "posted_at" .= txPostedAt t
      , "settled_at" .= txSettledAt t
      , "merchant" .= txMerchant t
      , "category" .= txCategory t
      , "original_amount" .= txOriginalAmount t
      , "billed_amount" .= txBilledAmount t
      , "channel" .= txChannel t
      , "geography" .= txGeography t
      , "attributes" .= Set.toList (txAttributes t)
      ]

instance FromJSON Transaction where
  parseJSON = withObject "Transaction" $ \o -> do
    tid <- o .: "id"
    occurred <- o .: "occurred_at"
    posted <- o .:? "posted_at"
    settled <- o .:? "settled_at"
    merchant <- o .: "merchant"
    category <- o .:? "category"
    billedM <- o .:? "billed_amount"
    originalM <- o .:? "original_amount"
    (original, billed) <- case (originalM, billedM) of
      (Just orig, Just b) -> pure (orig, b)
      (Just orig, Nothing) -> pure (orig, orig) -- billed in the merchant currency until FX is applied
      (Nothing, Just b) -> pure (b, b)
      (Nothing, Nothing) -> fail "transaction needs billed_amount and/or original_amount"
    channel <- o .:? "channel" .!= DirectCard
    geography <- o .:? "geography" .!= Domestic
    attrs <- o .:? "attributes" .!= []
    pure
      Transaction
        { txId = tid
        , txOccurredAt = occurred
        , txPostedAt = posted
        , txSettledAt = settled
        , txMerchant = merchant
        , txCategory = category
        , txOriginalAmount = original
        , txBilledAmount = billed
        , txChannel = channel
        , txGeography = geography
        , txAttributes = Set.fromList attrs
        }

-- | The transaction's instant under a date basis, if recorded.
dateFor :: DateBasis -> Transaction -> Maybe Instant
dateFor basis t = case basis of
  OccurredDate -> Just (txOccurredAt t)
  PostedDate -> txPostedAt t
  SettledDate -> txSettledAt t

-- | Canonical ordering key: (rule-specific date basis, transaction id).
-- Equal instants are broken by transaction id so ordering is total.
data OrderingKey = OrderingKey
  { okInstant :: Instant
  , okTransactionId :: TransactionId
  }
  deriving stock (Eq, Ord, Show)

data MissingDate = MissingDate
  { mdTransaction :: TransactionId
  , mdBasis :: DateBasis
  }
  deriving stock (Eq, Show)

orderingKey :: DateBasis -> Transaction -> Either MissingDate OrderingKey
orderingKey basis t = case dateFor basis t of
  Just i -> Right (OrderingKey i (txId t))
  Nothing -> Left (MissingDate (txId t) basis)

-- | Deterministic sort by 'orderingKey'. Fails explicitly if any transaction
-- lacks the required date instead of guessing.
sortTransactions :: DateBasis -> [Transaction] -> Either MissingDate [Transaction]
sortTransactions basis txs = do
  keyed <- for txs $ \t -> (,t) <$> orderingKey basis t
  pure (map snd (sortOn fst keyed))
