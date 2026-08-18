-- | Builders shared by evaluator tests.
module EvalTestUtil
  ( programFromYaml
  , programWith
  , simpleCardHeader
  , purchase
  , purchaseAt
  , purchaseWith
  , reversalOf
  , ledgerOf
  , evalOk
  , evalOkWith
  , ruleTraces
  , rewardedAmounts
  , outcomeFor
  , setCategory
  , setMerchant
  , setChannel
  , setGeography
  , setAttributes
  , setPosted
  , setSettled
  , mkEnv
  ) where

import CardEngine.Compile
import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import TestUtil (inst)

programFromYaml :: [String] -> CoreProgram
programFromYaml ls = case compileYaml defaultCompileOptions (encodeUtf8 (T.pack (unlines ls))) of
  Left errs -> error ("test program failed to compile: " <> show errs)
  Right p -> p

programWith :: [Assumption] -> [String] -> CoreProgram
programWith as ls = case compileYaml (CompileOptions as) (encodeUtf8 (T.pack (unlines ls))) of
  Left errs -> error ("test program failed to compile: " <> show errs)
  Right p -> p

-- | A minimal card header with an explicit occurred-date basis.
simpleCardHeader :: [String]
simpleCardHeader =
  [ "dsl_version: 1"
  , "card:"
  , "  id: test-card"
  , "  display_name: Test Card"
  , "  date_basis: occurred_date"
  ]

-- | Domestic direct-card purchase at @merchant@ for @amount@ won.
purchase :: String -> String -> String -> Integer -> Transaction
purchase ident when merchant amount =
  Transaction
    { txId = TransactionId (T.pack ident)
    , txOccurredAt = inst when
    , txPostedAt = Nothing
    , txSettledAt = Nothing
    , txMerchant = Merchant (MerchantId (T.pack merchant)) Nothing
    , txCategory = Nothing
    , txOriginalAmount = krw amount
    , txBilledAmount = krw amount
    , txChannel = DirectCard
    , txGeography = Domestic
    , txAttributes = Set.empty
    }

purchaseAt :: String -> String -> Integer -> Transaction
purchaseAt ident when = purchase ident when "shop"

purchaseWith :: (Transaction -> Transaction) -> String -> String -> String -> Integer -> Transaction
purchaseWith f ident when merchant amount = f (purchase ident when merchant amount)

setCategory :: String -> Transaction -> Transaction
setCategory c t = t{txCategory = Just (MerchantCategory (T.pack c))}

setMerchant :: String -> Transaction -> Transaction
setMerchant m t = t{txMerchant = Merchant (MerchantId (T.pack m)) Nothing}

setChannel :: PaymentChannel -> Transaction -> Transaction
setChannel c t = t{txChannel = c}

setGeography :: TransactionGeography -> Transaction -> Transaction
setGeography g t = t{txGeography = g}

setAttributes :: [String] -> Transaction -> Transaction
setAttributes as t = t{txAttributes = Set.fromList (map (TransactionAttribute . T.pack) as)}

setPosted :: String -> Transaction -> Transaction
setPosted when t = t{txPostedAt = Just (inst when)}

setSettled :: String -> Transaction -> Transaction
setSettled when t = t{txSettledAt = Just (inst when)}

reversalOf :: String -> String -> String -> LedgerEvent
reversalOf ident target when = PurchaseReversed (Reversal (ReversalId (T.pack ident)) (TransactionId (T.pack target)) (inst when) Nothing)

ledgerOf :: [LedgerEvent] -> Ledger
ledgerOf = Ledger 1

mkEnv :: (Int, Int) -> (Int, Int) -> EvalEnvironment
mkEnv (y1, m1) (y2, m2) = defaultEnvironment{envAnalysisPeriod = Just (MonthKey (fromIntegral y1) m1, MonthKey (fromIntegral y2) m2)}

evalOk :: CoreProgram -> Ledger -> Evaluation
evalOk = evalOkWith defaultEnvironment

evalOkWith :: EvalEnvironment -> CoreProgram -> Ledger -> Evaluation
evalOkWith env p l = case evaluate env p l of
  Left err -> error ("evaluation failed: " <> show err)
  Right e -> e

ruleTraces :: Evaluation -> [RuleTrace]
ruleTraces e = [rt | RuleEvaluated rt <- evTrace e]

-- | Final rewards granted, in trace order, as (transaction, rule, amount).
rewardedAmounts :: Evaluation -> [(TransactionId, RuleId, Money)]
rewardedAmounts e = [(rtTransaction rt, rtRule rt, rdFinalReward d) | rt <- ruleTraces e, Rewarded d <- [rtOutcome rt]]

outcomeFor :: String -> String -> Evaluation -> Maybe RuleOutcome
outcomeFor t r e =
  case [rtOutcome rt | rt <- ruleTraces e, rtTransaction rt == TransactionId (T.pack t), rtRule rt == RuleId (T.pack r)] of
    (o : _) -> Just o
    [] -> Nothing
