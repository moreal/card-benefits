-- | Ledger normalisation for one card program: currency check, reversal
-- classification, deterministic event ordering (ARCHITECTURE.md §21 steps 1–3).
module CardEngine.Eval.Normalize
  ( EvalEvent (..)
  , NormalizedLedger (..)
  , normalizeLedger
  , applyFx
  , canonicalLedger
  , transactionMonth
  , reversalInstant
  ) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Trace (TraceEvent (..))
import CardEngine.Surface.Types (ReversalHandling (..))
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money (Currency, moneyCurrency)
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)

-- | Events the evaluator steps over, already in canonical order.
data EvalEvent
  = EvPurchase Transaction
  | -- | A clawback of the reward previously granted to the transaction,
    -- booked in the reversal's period.
    EvClawback Transaction Reversal
  deriving stock (Eq, Show)

data NormalizedLedger = NormalizedLedger
  { nlEvents :: [EvalEvent]
  -- ^ Ordered events for reward evaluation.
  , nlRemoved :: [(Transaction, Reversal, MonthKey)]
  -- ^ Purchases removed under 'RestoreOriginalPeriod' (with their reversal
  -- and the purchase's period).
  , nlAllPurchases :: [Transaction]
  -- ^ Every purchase, reversed or not (spend metrics decide themselves).
  , nlReversalOf :: Map TransactionId Reversal
  , nlFxTrace :: [TraceEvent]
  -- ^ FX conversions performed (in canonical purchase order).
  }
  deriving stock (Eq, Show)

-- | Canonical form of a ledger: purchases sorted by (occurred, id), then
-- reversals sorted by (occurred, id). Two ledgers with the same events in
-- different input order have the same canonical form (and scenario hash).
canonicalLedger :: Ledger -> Ledger
canonicalLedger l =
  l
    { ledgerEvents =
        map PurchasePosted (sortOn (\t -> (txOccurredAt t, txId t)) (ledgerTransactions l))
          <> map PurchaseReversed (sortOn (\r -> (revOccurredAt r, revId r)) (ledgerReversals l))
    }

-- | The month a transaction belongs to under the card's date basis.
transactionMonth :: CoreProgram -> Transaction -> Either EvalError MonthKey
transactionMonth p t = case dateFor (cpDateBasis p) t of
  Nothing -> Left (MissingTransactionDate (txId t) (cpDateBasis p))
  Just i -> Right (monthKeyOf (cpTimezone p) i)

-- | Instant of a reversal under the card's date basis: occurred date, or the
-- posted date when the card uses posted/settled dates and it is recorded.
-- (Documented engine convention; see docs/decisions/0003.)
reversalInstant :: CoreProgram -> Reversal -> Instant
reversalInstant p r = case cpDateBasis p of
  OccurredDate -> revOccurredAt r
  _ -> fromMaybe (revOccurredAt r) (revPostedAt r)

-- | Derive the billed amount of a transaction whose billed currency differs
-- from the card's billing currency, using exactly one supplied quote.
applyFx :: EvalEnvironment -> Currency -> Transaction -> Either EvalError (Transaction, Maybe TraceEvent)
applyFx env billing t
  | from == billing = Right (t, Nothing)
  | otherwise = case [q | q <- envFxQuotes env, fxBase q == from, fxQuote q == billing] of
      [] -> Left (MissingFxQuote (txId t) from billing)
      [q] ->
        let billed = convertWithQuote q (txBilledAmount t)
         in Right (t{txBilledAmount = billed}, Just (FxApplied (txId t) (txBilledAmount t) billed (fxRate q) (fxSourceText (fxSource q)) (fxSnapshotId q)))
      _ -> Left (AmbiguousFxQuote (txId t) from billing)
  where
    from = moneyCurrency (txBilledAmount t)

normalizeLedger :: EvalEnvironment -> CoreProgram -> Ledger -> Either EvalError NormalizedLedger
normalizeLedger env p ledger = do
  either (Left . LedgerInvalid) Right (validateLedger ledger)
  converted <- mapM (applyFx env (cpBillingCurrency p)) (sortOn (\t -> (txOccurredAt t, txId t)) (ledgerTransactions ledger))
  let purchases = map fst converted
      fxTrace = [e | (_, Just e) <- converted]
      reversals = ledgerReversals ledger
      byId = Map.fromList [(txId t, t) | t <- purchases]
  mapM_ checkCurrency purchases
  classified <- mapM (classify byId) reversals
  let reversalOf = Map.fromList [(revReverses r, r) | r <- reversals]
      removedIds = Map.fromList [(txId t, ()) | (t, _, _, RestoreOriginalPeriod) <- classified]
      removed = sortOn (\(t, _, _) -> (txOccurredAt t, txId t)) [(t, r, m) | (t, r, m, RestoreOriginalPeriod) <- classified]
      clawbacks = [(t, r) | (t, r, _, ClawbackInReversalPeriod) <- classified]
  keyedPurchases <-
    mapM
      (\t -> (\i -> ((i, 0 :: Int, unTransactionId (txId t)), EvPurchase t)) <$> instantOf t)
      [t | t <- purchases, not (Map.member (txId t) removedIds)]
  let keyedClawbacks = [((reversalInstant p r, 1, unReversalId (revId r)), EvClawback t r) | (t, r) <- clawbacks]
      events = map snd (sortOn fst (keyedPurchases <> keyedClawbacks))
  pure
    NormalizedLedger
      { nlEvents = events
      , nlRemoved = removed
      , nlAllPurchases = purchases
      , nlReversalOf = reversalOf
      , nlFxTrace = fxTrace
      }
  where
    checkCurrency t
      | moneyCurrency (txBilledAmount t) == cpBillingCurrency p = Right ()
      | otherwise = Left (LedgerCurrencyMismatch (txId t) (cpBillingCurrency p) (moneyCurrency (txBilledAmount t)))

    instantOf t = case dateFor (cpDateBasis p) t of
      Nothing -> Left (MissingTransactionDate (txId t) (cpDateBasis p))
      Just i -> Right i

    classify byId r = do
      -- validateLedger guarantees the target exists
      let t = byId Map.! revReverses r
      purchaseMonth <- transactionMonth p t
      let reversalMonth = monthKeyOf (cpTimezone p) (reversalInstant p r)
          policy = cpReversalPolicy p
      handling <-
        if reversalMonth == purchaseMonth
          then maybe (Left (UnsupportedReversal (revId r) (txId t) SamePeriodPolicyUnspecified)) Right (rpSamePeriod policy)
          else maybe (Left (UnsupportedReversal (revId r) (txId t) LaterPeriodPolicyUnspecified)) Right (rpLaterPeriod policy)
      pure (t, r, purchaseMonth, handling)
