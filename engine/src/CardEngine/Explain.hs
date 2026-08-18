-- | Structured, human-readable explanation generated from trace data
-- (ARCHITECTURE.md §46). No LLM is involved; an LLM may later paraphrase
-- these lines, but this structure remains the source of truth.
module CardEngine.Explain
  ( ExplanationLine (..)
  , explainEvaluation
  , renderMoney
  , renderLines
  ) where

import CardEngine.Core.Program
import CardEngine.Eval.Result
import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Time (renderMonthKey)
import Data.Aeson (ToJSON (..), object, (.=))
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T

data ExplanationLine = ExplanationLine
  { elKind :: Text
  , elText :: Text
  }
  deriving stock (Eq, Show)

instance ToJSON ExplanationLine where
  toJSON l = object ["kind" .= elKind l, "text" .= elText l]

-- | @₩14,500@ style rendering (thousands separators, minor units for
-- currencies that have them).
renderMoney :: Money -> Text
renderMoney (Money cur n) = sign <> symbol <> major' <> minorPart
  where
    digits = currencyMinorDigits cur
    absN = abs n
    (majorN, minorN) = absN `divMod` (10 ^ digits)
    sign = if n < 0 then "-" else ""
    symbol = case cur of
      KRW -> "₩"
      USD -> "$"
      CurrencyCode c -> c <> " "
    major' = T.pack (group (show majorN))
    minorPart = if digits == 0 then "" else "." <> T.justifyRight digits '0' (T.pack (show minorN))
    group s = reverse (T.unpack (T.intercalate "," (T.chunksOf 3 (T.pack (reverse s)))))

renderLines :: [ExplanationLine] -> Text
renderLines = T.unlines . map elText

-- | Explain one evaluation: total, per-rule totals, pool usage, fees, net.
explainEvaluation :: CoreProgram -> Evaluation -> [ExplanationLine]
explainEvaluation p e =
  [ExplanationLine "headline" (cpDisplayName p <> " received " <> renderMoney (evGrossRewards e) <> " over " <> months <> ".")]
    <> ruleLines
    <> poolLines
    <> feeLines
    <> [ExplanationLine "net" ("Net card value: " <> renderMoney (evNetCardValue e) <> ".")]
    <> assumptionLines
  where
    periods = evPeriods e
    months = case length periods of
      1 -> "1 month (" <> renderMonthKey (psPeriod (head' periods)) <> ")"
      n -> T.pack (show n) <> " months"
    head' (x : _) = x
    head' [] = error "unreachable: months == 1"
    ruleTotals = Map.toList (Map.unionsWith (\a b -> Money (moneyCurrency a) (moneyMinorUnits a + moneyMinorUnits b)) (map psRuleTotals periods))
    ruleName rid = maybe (unRuleId rid) (\r -> maybe (unRuleId rid) id (brDisplayName r)) (lookupRule rid p)
    ruleLines =
      [ ExplanationLine "rule" ("- " <> ruleName rid <> ": " <> renderMoney m)
      | (rid, m) <- sortOn (negate . moneyMinorUnits . snd) ruleTotals
      ]
    poolLines =
      [ ExplanationLine "pool" ("- " <> poolName (puPool u) <> " used: " <> renderMoney (puUsed u) <> " / " <> renderMoney (puCapacity u) <> " (" <> renderMonthKey (psPeriod ps) <> ")")
      | ps <- periods
      , u <- psPools ps
      ]
    poolName pid = maybe (unPoolId pid) (\pool -> maybe (unPoolId pid) id (bpDisplayName pool)) (Map.lookup pid (cpPools p))
    feeLines =
      [ExplanationLine "fees" ("- Card fees: " <> renderMoney (evCardFees e)) | not (isZeroMoney (evCardFees e))]
        <> [ExplanationLine "fees" ("- Foreign fees: " <> renderMoney (evForeignFees e)) | not (isZeroMoney (evForeignFees e))]
    assumptionLines =
      [ExplanationLine "assumption" ("- Assumption: " <> renderPath a <> " = " <> T.pack (show (aaValue a))) | a <- cpAssumptions p]
    renderPath a = T.pack (show (aaPath a))
