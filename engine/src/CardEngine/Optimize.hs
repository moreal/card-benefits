-- | Finite exact optimizer (ARCHITECTURE.md §30–§31, Phase A).
--
-- Decision variables are exactly the declared flexibilities of a scenario:
-- payment alternative, batch count, purchase date within the window, and
-- card assignment among owned cards. Every candidate is a legal 'Plan', so
-- required demand is preserved by construction; the result additionally
-- re-checks demand conservation and dominance over the baseline.
module CardEngine.Optimize
  ( OptimizationEnvironment (..)
  , defaultOptimizationEnvironment
  , OptimizationError (..)
  , PlanOutcome (..)
  , CardOutcome (..)
  , StrategyStep (..)
  , OptimizationResult (..)
  , optimize
  , enumeratePlans
  , planComplexity
  ) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment (EvalEnvironment)
import CardEngine.Eval.Error (EvalError)
import CardEngine.Eval.Evaluate (evaluate, evaluateVerified)
import CardEngine.Eval.Result
import CardEngine.Explain (renderMoney)
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (Ledger)
import CardEngine.Types.Money
import Data.Aeson (ToJSON (..), object, (.=))
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T

data OptimizationEnvironment = OptimizationEnvironment
  { oeVerifiedOnly :: Bool
  , oeMaxPlans :: Int
  -- ^ Upper bound on the number of candidate plans (explicit failure
  -- beyond it, never silent truncation).
  }
  deriving stock (Eq, Show)

defaultOptimizationEnvironment :: OptimizationEnvironment
defaultOptimizationEnvironment = OptimizationEnvironment{oeVerifiedOnly = True, oeMaxPlans = 5000}

data OptimizationError
  = OptimizationScenarioInvalid ScenarioError
  | NoOwnedCards
  | CardNotInPortfolio CardId
  | SearchSpaceTooLarge Int Int
  | OptimizationEvaluationFailed CardId EvalError
  | MixedCurrenciesInPortfolio
  deriving stock (Eq, Show)

instance ToJSON OptimizationError where
  toJSON = \case
    OptimizationScenarioInvalid e -> object ["code" .= ("scenario_invalid" :: Text), "error" .= e]
    NoOwnedCards -> object ["code" .= ("no_owned_cards" :: Text), "message" .= ("the scenario lists no cards_owned" :: Text)]
    CardNotInPortfolio c -> object ["code" .= ("card_not_in_portfolio" :: Text), "card_id" .= c]
    SearchSpaceTooLarge n limit -> object ["code" .= ("search_space_too_large" :: Text), "plans" .= n, "limit" .= limit]
    OptimizationEvaluationFailed c e -> object ["code" .= ("evaluation_failed" :: Text), "card_id" .= c, "error" .= e]
    MixedCurrenciesInPortfolio -> object ["code" .= ("mixed_currencies" :: Text)]

data CardOutcome = CardOutcome
  { coCard :: CardId
  , coGrossRewards :: Money
  , coCardFees :: Money
  , coForeignFees :: Money
  , coNetValue :: Money
  , coEvaluation :: Evaluation
  }
  deriving stock (Eq, Show)

instance ToJSON CardOutcome where
  toJSON c =
    object
      [ "card_id" .= coCard c
      , "gross_rewards" .= coGrossRewards c
      , "card_fees" .= coCardFees c
      , "foreign_fees" .= coForeignFees c
      , "net_value" .= coNetValue c
      , "evaluation" .= coEvaluation c
      ]

data PlanOutcome = PlanOutcome
  { poPlan :: Plan
  , poNetValue :: Money
  , poComplexity :: Int
  , poCards :: [CardOutcome]
  , poDemandTotals :: Map Text Money
  , poConserved :: Bool
  -- ^ Demand conservation re-checked on the generated ledgers.
  }
  deriving stock (Eq, Show)

instance ToJSON PlanOutcome where
  toJSON p =
    object
      [ "plan" .= poPlan p
      , "net_value" .= poNetValue p
      , "complexity" .= poComplexity p
      , "cards" .= poCards p
      , "demand_totals" .= poDemandTotals p
      , "demand_conserved" .= poConserved p
      ]

-- | One human-readable difference between the baseline and the chosen plan.
data StrategyStep = StrategyStep
  { ssDemand :: Text
  , ssKind :: Text
  , ssFrom :: Text
  , ssTo :: Text
  , ssText :: Text
  }
  deriving stock (Eq, Show)

instance ToJSON StrategyStep where
  toJSON s = object ["demand" .= ssDemand s, "kind" .= ssKind s, "from" .= ssFrom s, "to" .= ssTo s, "text" .= ssText s]

data OptimizationResult = OptimizationResult
  { orBaseline :: PlanOutcome
  , orBest :: PlanOutcome
  , orImprovement :: Money
  , orImprovementPerMonth :: Money
  , orPlansEvaluated :: Int
  , orStrategy :: [StrategyStep]
  , orDemandConserved :: Bool
  , orExplanation :: [Text]
  }
  deriving stock (Eq, Show)

instance ToJSON OptimizationResult where
  toJSON r =
    object
      [ "baseline" .= orBaseline r
      , "best" .= orBest r
      , "improvement" .= orImprovement r
      , "improvement_per_month" .= orImprovementPerMonth r
      , "plans_evaluated" .= orPlansEvaluated r
      , "strategy" .= orStrategy r
      , "demand_conserved" .= orDemandConserved r
      , "explanation" .= orExplanation r
      ]

-- | Every legal plan of the scenario over the owned cards (cartesian product
-- of the per-demand choice sets). Date choices are the start, middle, and
-- end of the declared window.
enumeratePlans :: Scenario -> [Plan]
enumeratePlans s = map Plan (sequence (map choicesFor (snDemands s)))
  where
    owned = snCardsOwned s
    choicesFor d =
      let flex = dmFlexibility d
          b = flBatching flex
          alts = case dmAlternatives d of
            [] -> [Nothing]
            as -> map (Just . paId) as
          batches = if btAllowed b then dedupe (btCurrent b : [btMin b .. btMax b]) else [btCurrent b]
          window = flDateWindowDays flex
          shifts = if window > 0 then dedupe [0, window `div` 2, window] else [0]
          cards = case (flCardAssignment flex, dmCard d) of
            (True, _) | not (null owned) -> map Just owned
            (_, Just c) -> [Just c]
            _ -> [primaryCard s]
       in [DemandChoice (dmId d) a n sh c | a <- alts, n <- batches, sh <- shifts, c <- cards]
    dedupe = foldr (\x acc -> if x `elem` acc then acc else x : acc) []

-- | Secondary objective: number of deviations from the baseline (card
-- switches, batch changes, date shifts, alternative changes).
planComplexity :: Plan -> Plan -> Int
planComplexity (Plan base) (Plan candidate) = sum (zipWith diff base candidate)
  where
    diff b c =
      length
        [ ()
        | (x, y) <-
            [ (T.pack (show (dcAlternative b)), T.pack (show (dcAlternative c)))
            , (T.pack (show (dcBatches b)), T.pack (show (dcBatches c)))
            , (T.pack (show (dcDayShift b)), T.pack (show (dcDayShift c)))
            , (T.pack (show (dcCard b)), T.pack (show (dcCard c)))
            ]
        , x /= y
        ]

optimize :: OptimizationEnvironment -> [CoreProgram] -> Scenario -> Either OptimizationError OptimizationResult
optimize oenv portfolio scenario = do
  case validateScenario scenario of
    (e : _) -> Left (OptimizationScenarioInvalid e)
    [] -> Right ()
  case snCardsOwned scenario of
    [] -> Left NoOwnedCards
    _ -> Right ()
  case [c | c <- snCardsOwned scenario, c `notElem` map cpCardId portfolio] of
    (c : _) -> Left (CardNotInPortfolio c)
    [] -> Right ()
  case portfolio of
    (p0 : rest) | any ((/= cpBillingCurrency p0) . cpBillingCurrency) rest -> Left MixedCurrenciesInPortfolio
    _ -> Right ()
  let cur = case portfolio of
        (p0 : _) -> cpBillingCurrency p0
        [] -> KRW
      programs = Map.fromList [(cpCardId p, p) | p <- portfolio]
      env = scenarioEnvironment scenario
      basePlan = baselinePlan scenario
      candidates = enumeratePlans scenario
      n = length candidates
  if n > oeMaxPlans oenv then Left (SearchSpaceTooLarge n (oeMaxPlans oenv)) else Right ()
  baseline <- outcomeOf cur programs env basePlan basePlan
  outcomes <- mapM (outcomeOf cur programs env basePlan) candidates
  let ranked = sortOn rank (baseline : outcomes)
      rank o = (negate (moneyMinorUnits (poNetValue o)), poComplexity o, show (poPlan o))
      best = case ranked of
        (b : _) -> b
        [] -> baseline
      improvement = Money cur (moneyMinorUnits (poNetValue best) - moneyMinorUnits (poNetValue baseline))
      months = max 1 (hzMonths (snHorizon scenario))
      conserved = poConserved best
      strategy = strategySteps scenario basePlan (poPlan best)
  pure
    OptimizationResult
      { orBaseline = baseline
      , orBest = best
      , orImprovement = improvement
      , orImprovementPerMonth = Money cur (moneyMinorUnits improvement `quot` fromIntegral months)
      , orPlansEvaluated = n
      , orStrategy = strategy
      , orDemandConserved = conserved
      , orExplanation = explanation improvement months strategy conserved
      }
  where
    outcomeOf cur programs env basePlan plan = do
      ledgers <- either (Left . OptimizationScenarioInvalid) Right (generateAssignedLedgers scenario plan)
      cards <- mapM (evalCard programs env) (Map.toList ledgers)
      pure
        PlanOutcome
          { poPlan = plan
          , poNetValue = Money cur (sum (map (moneyMinorUnits . coNetValue) cards))
          , poComplexity = planComplexity basePlan plan
          , poCards = cards
          , poDemandTotals = Map.unionsWith addMoney' (map demandTotals (Map.elems ledgers))
          , poConserved = demandConserved scenario plan ledgers
          }
    addMoney' a b = Money (moneyCurrency a) (moneyMinorUnits a + moneyMinorUnits b)
    evalCard :: Map CardId CoreProgram -> EvalEnvironment -> (CardId, Ledger) -> Either OptimizationError CardOutcome
    evalCard programs env (cid, ledger) = do
      p <- maybe (Left (CardNotInPortfolio cid)) Right (Map.lookup cid programs)
      let run = if oeVerifiedOnly oenv then evaluateVerified else evaluate
      e <- either (Left . OptimizationEvaluationFailed cid) Right (run env p ledger)
      pure (CardOutcome cid (evGrossRewards e) (evCardFees e) (evForeignFees e) (evNetCardValue e) e)

strategySteps :: Scenario -> Plan -> Plan -> [StrategyStep]
strategySteps s (Plan base) (Plan best) = concat (zipWith steps base best)
  where
    nameOf did = fromMaybe did (lookup did [(dmId d, fromMaybe (dmId d) (dmDisplayName d)) | d <- snDemands s])
    steps b c =
      [ StrategyStep (dcDemand b) "batching" (tshow (dcBatches b)) (tshow (dcBatches c)) ("Batch " <> nameOf (dcDemand b) <> " into " <> tshow (dcBatches c) <> " order(s) per month instead of " <> tshow (dcBatches b) <> ". Keep the total unchanged.")
      | dcBatches b /= dcBatches c
      ]
        <> [ StrategyStep (dcDemand b) "date" (tshow (dcDayShift b)) (tshow (dcDayShift c)) ("Move " <> nameOf (dcDemand b) <> " by " <> tshow (dcDayShift c) <> " day(s) within its declared window.")
           | dcDayShift b /= dcDayShift c
           ]
        <> [ StrategyStep (dcDemand b) "alternative" (fromMaybe "-" (dcAlternative b)) (fromMaybe "-" (dcAlternative c)) ("Pay " <> nameOf (dcDemand b) <> " via " <> fromMaybe "-" (dcAlternative c) <> " instead of " <> fromMaybe "-" (dcAlternative b) <> ".")
           | dcAlternative b /= dcAlternative c
           ]
        <> [ StrategyStep (dcDemand b) "card" (maybe "-" unCardId (dcCard b)) (maybe "-" unCardId (dcCard c)) ("Pay " <> nameOf (dcDemand b) <> " with " <> maybe "-" unCardId (dcCard c) <> ".")
           | dcCard b /= dcCard c
           ]
    tshow :: Show a => a -> Text
    tshow = T.pack . show

explanation :: Money -> Int -> [StrategyStep] -> Bool -> [Text]
explanation improvement months strategy conserved =
  (if null strategy then ["The current plan is already optimal among the declared alternatives."] else map ssText strategy)
    <> ["Total planned consumption is unchanged." | conserved]
    <> ["Estimated improvement: " <> renderMoney improvement <> " over " <> T.pack (show months) <> " month(s) (" <> renderMoney (Money (moneyCurrency improvement) (moneyMinorUnits improvement `quot` fromIntegral (max 1 months))) <> "/month)."]
