-- | Version identifiers that must be reported with every engine result
-- (ARCHITECTURE.md §48 Observability).
module CardEngine.Version
  ( engineVersion
  , surfaceDslVersion
  , coreSemanticsVersion
  , compilerVersion
  ) where

import Data.Text (Text)

-- | Version of the engine package as a whole.
engineVersion :: Text
engineVersion = "0.1.0"

-- | Schema version of the Surface DSL accepted by the parser.
surfaceDslVersion :: Int
surfaceDslVersion = 1

-- | Version of the Core DSL semantics implemented by the evaluator.
-- Bump whenever the financial meaning of an existing construct changes.
coreSemanticsVersion :: Int
coreSemanticsVersion = 1

-- | Version of the Surface -> Core compiler.
compilerVersion :: Text
compilerVersion = "0.1.0"
