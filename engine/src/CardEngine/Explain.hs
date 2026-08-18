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
      Points (PointsId pid) -> pid <> " "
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
    <> pointsLines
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
    pointsLines =
      [ ExplanationLine "points" ("- " <> pointsName pid <> ": " <> T.pack (show n) <> " points, valued at " <> renderMoney (Money cur (n * moneyMinorUnits (pdValuePerPoint d))) <> " (" <> renderMoney (pdValuePerPoint d) <> " per point)")
      | (pid, n) <- Map.toList (evPointsEarned e)
      , Just d <- [Map.lookup pid (cpPoints p)]
      ]
    cur = cpBillingCurrency p
    pointsName pid = maybe (unPointsId pid) (\d -> maybe (unPointsId pid) id (pdDisplayName d)) (Map.lookup pid (cpPoints p))
    ruleLines =
      [ ExplanationLine "rule" ("- " <> ruleName rid <> ": " <> renderMoney m)
      | (rid, m) <- sortOn (negate . moneyMinorUnits . snd) ruleTotals
      ]
    -- one line per pool when every month looks the same, else one per month
    poolLines = concatMap poolLinesFor poolIds
    poolIds = Map.keys (Map.fromList [(puPool u, ()) | ps <- periods, u <- psPools ps])
    poolLinesFor pid =
      let usages = [(psPeriod ps, u) | ps <- periods, u <- psPools ps, puPool u == pid]
          same = case usages of
            ((_, u0) : rest) -> all (\(_, u) -> puUsed u == puUsed u0 && puCapacity u == puCapacity u0) rest
            [] -> True
       in case usages of
            ((_, u0) : _)
              | same && length usages > 1 ->
                  [ExplanationLine "pool" ("- " <> poolName pid <> " used: " <> renderMoney (puUsed u0) <> " / " <> renderMoney (puCapacity u0) <> " every month (" <> T.pack (show (length usages)) <> " months)")]
            _ ->
              [ ExplanationLine "pool" ("- " <> poolName pid <> " used: " <> renderMoney (puUsed u) <> " / " <> renderMoney (puCapacity u) <> " (" <> renderMonthKey m <> ")")
              | (m, u) <- usages
              ]
    poolName pid = maybe (unPoolId pid) (\pool -> maybe (unPoolId pid) id (bpDisplayName pool)) (Map.lookup pid (cpPools p))
    feeLines =
      [ExplanationLine "fees" ("- Card fees: " <> renderMoney (evCardFees e)) | not (isZeroMoney (evCardFees e))]
        <> [ExplanationLine "fees" ("- Foreign fees: " <> renderMoney (evForeignFees e)) | not (isZeroMoney (evForeignFees e))]
    assumptionLines =
      [ExplanationLine "assumption" ("- Assumption: " <> renderPath a <> " = " <> T.pack (show (aaValue a))) | a <- cpAssumptions p]
    renderPath a = T.pack (show (aaPath a))
