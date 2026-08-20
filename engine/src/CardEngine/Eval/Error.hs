-- | Evaluation errors. Explicit failure is preferred to silent fallback
-- (ARCHITECTURE.md §52).
module CardEngine.Eval.Error
  ( EvalError (..)
  , ReversalGap (..)
  ) where

import CardEngine.Core.Expr (ExprError)
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (LedgerError)
import CardEngine.Types.Money (Currency, CurrencyMismatch)
import CardEngine.Types.Predicate (PredicateError)
import CardEngine.Types.Provenance (VerificationStatus)
import CardEngine.Types.Time (DateBasis)
import Data.Aeson (ToJSON (..), object, (.=))
import Data.Text (Text)
import Data.Text qualified as T

data ReversalGap
  = SamePeriodPolicyUnspecified
  | LaterPeriodPolicyUnspecified
  | MetricRefundPolicyUnspecified MetricId
  deriving stock (Eq, Show)

data EvalError
  = LedgerInvalid LedgerError
  | -- | A billed amount is not in the card's billing currency and no FX
    -- quote for that pair was supplied.
    MissingFxQuote TransactionId Currency Currency
  | -- | More than one quote was supplied for the same currency pair.
    AmbiguousFxQuote TransactionId Currency Currency
  | -- | A billed amount is not in the card's billing currency (after FX).
    LedgerCurrencyMismatch TransactionId Currency Currency
  | -- | The program (or a metric) needs a date the transaction lacks.
    MissingTransactionDate TransactionId DateBasis
  | -- | The ledger contains a reversal the card's stated semantics do not cover.
    UnsupportedReversal ReversalId TransactionId ReversalGap
  | -- | A ledger whose normalisation produces clawback events cannot be
    -- evaluated against a program with month-end-settled rules: a settlement
    -- grant has no defined clawback moment (decision 0021).
    UnsupportedClawbackWithDeferredSettlement RuleId ReversalId
  | PredicateFailure TransactionId PredicateError
  | CapacityFailure PoolId ExprError
  | ProgramNotVerified VerificationStatus
  | InternalCurrencyError Text CurrencyMismatch
  | EmptyAnalysisPeriod
  deriving stock (Eq, Show)

instance ToJSON EvalError where
  toJSON e = object ["code" .= code, "message" .= message]
    where
      tshow :: Show a => a -> Text
      tshow = T.pack . show
      (code, message) = case e of
        LedgerInvalid le -> ("ledger_invalid" :: Text, tshow le)
        MissingFxQuote t from to -> ("missing_fx_quote", "transaction " <> unTransactionId t <> " is in " <> tshow from <> " but no " <> tshow from <> "→" <> tshow to <> " FX quote was supplied")
        AmbiguousFxQuote t from to -> ("ambiguous_fx_quote", "several " <> tshow from <> "→" <> tshow to <> " FX quotes supplied (transaction " <> unTransactionId t <> ")")
        LedgerCurrencyMismatch t ex ac -> ("ledger_currency_mismatch", "transaction " <> unTransactionId t <> " billed in " <> tshow ac <> ", card bills in " <> tshow ex)
        MissingTransactionDate t b -> ("missing_transaction_date", "transaction " <> unTransactionId t <> " lacks " <> tshow b)
        UnsupportedReversal r t gap -> ("unsupported_reversal", "reversal " <> unReversalId r <> " of " <> unTransactionId t <> ": " <> tshow gap)
        UnsupportedClawbackWithDeferredSettlement r rv -> ("unsupported_reversal_with_deferred_settlement", "reversal " <> unReversalId rv <> " needs a clawback, but rule " <> unRuleId r <> " settles at month end and no clawback moment is defined for settlement grants")
        PredicateFailure t pe -> ("predicate_failure", unTransactionId t <> ": " <> tshow pe)
        CapacityFailure p ee -> ("capacity_failure", unPoolId p <> ": " <> tshow ee)
        ProgramNotVerified st -> ("program_not_verified", "verified evaluation refused: program status is " <> tshow st)
        InternalCurrencyError ctx cm -> ("internal_currency_error", ctx <> ": " <> tshow cm)
        EmptyAnalysisPeriod -> ("empty_analysis_period", "no months to evaluate")
