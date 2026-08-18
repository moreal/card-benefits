{-# LANGUAGE GADTs #-}

-- | Small typed expression language (ARCHITECTURE.md §13).
--
-- The GADT keeps 'Money', 'Rate' and 'Bool' expressions from being mixed. It
-- is deliberately tiny: it exists to lower structured constructs such as
-- tiered pool capacity into one evaluable form, not to let anyone author
-- arbitrary formulas.
module CardEngine.Core.Expr
  ( Expr (..)
  , ExprEnv (..)
  , ExprError (..)
  , evalExpr
  , exprMoneyLiterals
  ) where

import CardEngine.Types.Ids (MetricId)
import CardEngine.Types.Money
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map

data Expr a where
  MoneyLiteral :: Money -> Expr Money
  RateLiteral :: Rate -> Expr Rate
  TransactionAmount :: Expr Money
  ApplyRate :: Rounding -> Expr Money -> Expr Rate -> Expr Money
  MinMoney :: Expr Money -> Expr Money -> Expr Money
  MaxMoney :: Expr Money -> Expr Money -> Expr Money
  MetricValue :: MetricId -> Expr Money
  GreaterEqual :: Expr Money -> Expr Money -> Expr Bool
  IfThenElse :: Expr Bool -> Expr a -> Expr a -> Expr a

deriving stock instance Show (Expr a)

data ExprEnv = ExprEnv
  { eeTransactionAmount :: Maybe Money
  , eeMetrics :: Map MetricId Money
  }

data ExprError
  = ExprCurrencyMismatch CurrencyMismatch
  | ExprUnknownMetric MetricId
  | ExprNoTransactionInScope
  deriving stock (Eq, Show)

evalExpr :: ExprEnv -> Expr a -> Either ExprError a
evalExpr env = go
  where
    go :: Expr b -> Either ExprError b
    go = \case
      MoneyLiteral m -> Right m
      RateLiteral r -> Right r
      TransactionAmount -> maybe (Left ExprNoTransactionInScope) Right (eeTransactionAmount env)
      ApplyRate rounding m r -> applyRate rounding <$> go r <*> go m
      MinMoney a b -> do
        x <- go a
        y <- go b
        either (Left . ExprCurrencyMismatch) Right (minMoney x y)
      MaxMoney a b -> do
        x <- go a
        y <- go b
        either (Left . ExprCurrencyMismatch) Right (maxMoney x y)
      MetricValue mid -> maybe (Left (ExprUnknownMetric mid)) Right (Map.lookup mid (eeMetrics env))
      GreaterEqual a b -> do
        x <- go a
        y <- go b
        either (Left . ExprCurrencyMismatch) (Right . (/= LT)) (compareMoney x y)
      IfThenElse c t e -> do
        b <- go c
        if b then go t else go e

-- | Money literals appearing anywhere in the expression (breakpoint
-- extraction and currency validation).
exprMoneyLiterals :: Expr a -> [Money]
exprMoneyLiterals = \case
  MoneyLiteral m -> [m]
  RateLiteral _ -> []
  TransactionAmount -> []
  ApplyRate _ m _ -> exprMoneyLiterals m
  MinMoney a b -> exprMoneyLiterals a <> exprMoneyLiterals b
  MaxMoney a b -> exprMoneyLiterals a <> exprMoneyLiterals b
  MetricValue _ -> []
  GreaterEqual a b -> exprMoneyLiterals a <> exprMoneyLiterals b
  IfThenElse c t e -> exprMoneyLiterals c <> exprMoneyLiterals t <> exprMoneyLiterals e
