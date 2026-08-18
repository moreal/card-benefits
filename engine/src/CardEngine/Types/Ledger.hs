-- | Ledger events (ARCHITECTURE.md §10). The first milestone supports posted
-- purchases and full reversals of a known purchase; partial refunds and
-- statement corrections are explicitly unsupported (they parse as errors,
-- never as silently ignored events).
module CardEngine.Types.Ledger
  ( Reversal (..)
  , LedgerEvent (..)
  , Ledger (..)
  , ledgerVersionSupported
  , LedgerError (..)
  , validateLedger
  , ledgerTransactions
  , ledgerReversals
  ) where

import CardEngine.Types.Ids
import CardEngine.Types.Time (Instant)
import CardEngine.Types.Transaction
import Data.Aeson
  ( FromJSON (..)
  , ToJSON (..)
  , object
  , withObject
  , (.:)
  , (.:?)
  , (.=)
  )
import Data.Aeson.Types (Parser)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)

-- | Full reversal (cancellation) of a previously posted purchase.
data Reversal = Reversal
  { revId :: ReversalId
  , revReverses :: TransactionId
  , revOccurredAt :: Instant
  , revPostedAt :: Maybe Instant
  }
  deriving stock (Eq, Show)

data LedgerEvent
  = PurchasePosted Transaction
  | PurchaseReversed Reversal
  deriving stock (Eq, Show)

instance ToJSON LedgerEvent where
  toJSON = \case
    PurchasePosted t -> object ["type" .= ("purchase" :: Text), "transaction" .= t]
    PurchaseReversed r ->
      object
        [ "type" .= ("reversal" :: Text)
        , "id" .= revId r
        , "reverses" .= revReverses r
        , "occurred_at" .= revOccurredAt r
        , "posted_at" .= revPostedAt r
        ]

instance FromJSON LedgerEvent where
  parseJSON = withObject "LedgerEvent" $ \o -> do
    ty <- o .: "type" :: Parser Text
    case ty of
      "purchase" -> PurchasePosted <$> o .: "transaction"
      "reversal" ->
        PurchaseReversed
          <$> (Reversal <$> o .: "id" <*> o .: "reverses" <*> o .: "occurred_at" <*> o .:? "posted_at")
      "partial_refund" -> fail "partial refunds are not supported yet (ARCHITECTURE.md §10); this is an explicit gap"
      "adjustment" -> fail "manual adjustments are not supported yet (ARCHITECTURE.md §10); this is an explicit gap"
      other -> fail ("unknown ledger event type: " <> show other)

ledgerVersionSupported :: Int
ledgerVersionSupported = 1

data Ledger = Ledger
  { ledgerVersion :: Int
  , ledgerEvents :: [LedgerEvent]
  }
  deriving stock (Eq, Show)

instance ToJSON Ledger where
  toJSON l = object ["ledger_version" .= ledgerVersion l, "events" .= ledgerEvents l]

instance FromJSON Ledger where
  parseJSON = withObject "Ledger" $ \o ->
    Ledger <$> o .: "ledger_version" <*> o .: "events"

data LedgerError
  = UnsupportedLedgerVersion Int
  | DuplicateTransactionId TransactionId
  | DuplicateReversalId ReversalId
  | UnknownReversalTarget ReversalId TransactionId
  | TransactionReversedTwice TransactionId
  | ReversalBeforePurchase ReversalId TransactionId
  deriving stock (Eq, Show)

-- | Structural validation independent of any card program.
validateLedger :: Ledger -> Either LedgerError ()
validateLedger l = do
  if ledgerVersion l /= ledgerVersionSupported
    then Left (UnsupportedLedgerVersion (ledgerVersion l))
    else Right ()
  txMap <- foldl' addTx (Right Map.empty) (ledgerTransactions l)
  _ <- foldl' (addRev txMap) (Right Set.empty) (ledgerReversals l)
  pure ()
  where
    addTx acc t = do
      m <- acc
      if Map.member (txId t) m then Left (DuplicateTransactionId (txId t)) else Right (Map.insert (txId t) t m)
    addRev :: Map TransactionId Transaction -> Either LedgerError (Set.Set (Either ReversalId TransactionId)) -> Reversal -> Either LedgerError (Set.Set (Either ReversalId TransactionId))
    addRev txMap acc r = do
      seen <- acc
      if Set.member (Left (revId r)) seen then Left (DuplicateReversalId (revId r)) else Right ()
      target <- maybe (Left (UnknownReversalTarget (revId r) (revReverses r))) Right (Map.lookup (revReverses r) txMap)
      if Set.member (Right (revReverses r)) seen then Left (TransactionReversedTwice (revReverses r)) else Right ()
      if revOccurredAt r < txOccurredAt target then Left (ReversalBeforePurchase (revId r) (revReverses r)) else Right ()
      pure (Set.insert (Left (revId r)) (Set.insert (Right (revReverses r)) seen))

ledgerTransactions :: Ledger -> [Transaction]
ledgerTransactions l = [t | PurchasePosted t <- ledgerEvents l]

ledgerReversals :: Ledger -> [Reversal]
ledgerReversals l = [r | PurchaseReversed r <- ledgerEvents l]
