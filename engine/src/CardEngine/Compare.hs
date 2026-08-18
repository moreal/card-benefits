-- | Card comparison (ARCHITECTURE.md §29): evaluate several programs over
-- the same ledger and environment, and report gross reward, fees, and net
-- value separately — never one opaque score.
module CardEngine.Compare
  ( ComparisonMode (..)
  , ComparisonEnvironment (..)
  , CardComparison (..)
  , ComparisonResult (..)
  , ComparisonError (..)
  , compareCards
  ) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error (EvalError)
import CardEngine.Eval.Evaluate (evaluate, evaluateVerified)
import CardEngine.Eval.Result
import CardEngine.Explain
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (Ledger)
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus)
import CardEngine.Types.Time (MonthKey, monthKeysBetween)
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, (.=))
import Data.Aeson.Types (typeMismatch)
import Data.List (sortOn)
import Data.Text (Text)

data ComparisonMode = CompareVerifiedOnly | CompareExploratory
  deriving stock (Eq, Show)

instance ToJSON ComparisonMode where
  toJSON = \case
    CompareVerifiedOnly -> "verified"
    CompareExploratory -> "exploratory"

instance FromJSON ComparisonMode where
  parseJSON = \case
    String "verified" -> pure CompareVerifiedOnly
    String "exploratory" -> pure CompareExploratory
    v -> typeMismatch "ComparisonMode (verified | exploratory)" v

data ComparisonEnvironment = ComparisonEnvironment
  { ceEval :: EvalEnvironment
  , ceMode :: ComparisonMode
  }
  deriving stock (Eq, Show)

data CardComparison = CardComparison
  { cmpCardId :: CardId
  , cmpDisplayName :: Text
  , cmpStatus :: VerificationStatus
  , cmpGrossRewards :: Money
  , cmpDiscounts :: Money
  , cmpCashback :: Money
  , cmpCardFees :: Money
  , cmpForeignFees :: Money
  , cmpNetValue :: Money
  , cmpMonthlyEquivalent :: Money
  -- ^ Presentation convenience: net value / months, rounded towards zero.
  -- The actual annual-fee cash flow is in 'cmpCardFees'.
  , cmpAssumptions :: [AppliedAssumption]
  , cmpExplanation :: [ExplanationLine]
  , cmpEvaluation :: Evaluation
  }
  deriving stock (Eq, Show)

instance ToJSON CardComparison where
  toJSON c =
    object
      [ "card_id" .= cmpCardId c
      , "display_name" .= cmpDisplayName c
      , "verification_status" .= cmpStatus c
      , "gross_rewards" .= cmpGrossRewards c
      , "discounts" .= cmpDiscounts c
      , "cashback" .= cmpCashback c
      , "card_fees" .= cmpCardFees c
      , "foreign_fees" .= cmpForeignFees c
      , "net_value" .= cmpNetValue c
      , "monthly_equivalent" .= cmpMonthlyEquivalent c
      , "assumptions" .= cmpAssumptions c
      , "explanation" .= cmpExplanation c
      , "evaluation" .= cmpEvaluation c
      ]

data ComparisonResult = ComparisonResult
  { crCards :: [CardComparison]
  -- ^ Sorted by net value (descending), ties by card id.
  , crWinner :: Maybe CardId
  , crAdvantage :: Maybe Money
  -- ^ Winner's net advantage over the runner-up (zero when tied or alone).
  , crAnalysisPeriod :: (MonthKey, MonthKey)
  , crMonths :: Int
  , crFeeMode :: FeeMode
  , crMode :: ComparisonMode
  , crExplanation :: [ExplanationLine]
  }
  deriving stock (Eq, Show)

instance ToJSON ComparisonResult where
  toJSON r =
    object
      [ "cards" .= crCards r
      , "winner" .= crWinner r
      , "advantage" .= crAdvantage r
      , "analysis_period" .= object ["from" .= fst (crAnalysisPeriod r), "to" .= snd (crAnalysisPeriod r)]
      , "months" .= crMonths r
      , "fee_mode" .= crFeeMode r
      , "mode" .= crMode r
      , "explanation" .= crExplanation r
      ]

data ComparisonError
  = NoCardsToCompare
  | CardEvaluationFailed CardId EvalError
  | MixedBillingCurrencies [(CardId, Currency)]
  | DuplicateCard CardId
  deriving stock (Eq, Show)

instance ToJSON ComparisonError where
  toJSON = \case
    NoCardsToCompare -> object ["code" .= ("no_cards" :: Text), "message" .= ("nothing to compare" :: Text)]
    CardEvaluationFailed cid err -> object ["code" .= ("card_evaluation_failed" :: Text), "card_id" .= cid, "error" .= err]
    MixedBillingCurrencies cs -> object ["code" .= ("mixed_billing_currencies" :: Text), "cards" .= [object ["card_id" .= c, "currency" .= cur] | (c, cur) <- cs]]
    DuplicateCard cid -> object ["code" .= ("duplicate_card" :: Text), "card_id" .= cid]

compareCards :: ComparisonEnvironment -> [CoreProgram] -> Ledger -> Either ComparisonError ComparisonResult
compareCards cenv programs ledger = do
  case programs of
    [] -> Left NoCardsToCompare
    _ -> Right ()
  case [cpCardId p | (i, p) <- zip [0 :: Int ..] programs, cpCardId p `elem` map cpCardId (take i programs)] of
    (d : _) -> Left (DuplicateCard d)
    [] -> Right ()
  case programs of
    (p0 : rest) | any ((/= cpBillingCurrency p0) . cpBillingCurrency) rest -> Left (MixedBillingCurrencies [(cpCardId p, cpBillingCurrency p) | p <- programs])
    _ -> Right ()
  evaluated <- mapM evalOne programs
  let (_, firstEval) = head' evaluated
      range = emAnalysisPeriod (evMeta firstEval)
      months = length (monthKeysBetween (fst range) (snd range))
      cards = sortOn (\c -> (negate (moneyMinorUnits (cmpNetValue c)), cmpCardId c)) (map (toComparison months) evaluated)
      winner = case cards of
        (w : _) -> Just (cmpCardId w)
        [] -> Nothing
      advantage = case cards of
        (w : r : _) -> Just (Money (moneyCurrency (cmpNetValue w)) (moneyMinorUnits (cmpNetValue w) - moneyMinorUnits (cmpNetValue r)))
        [w] -> Just (zeroMoney (moneyCurrency (cmpNetValue w)))
        [] -> Nothing
  pure
    ComparisonResult
      { crCards = cards
      , crWinner = winner
      , crAdvantage = advantage
      , crAnalysisPeriod = range
      , crMonths = months
      , crFeeMode = envFeeMode (ceEval cenv)
      , crMode = ceMode cenv
      , crExplanation = summaryLines cards advantage
      }
  where
    head' (x : _) = x
    head' [] = error "unreachable: programs is non-empty"
    evalOne p =
      let run = case ceMode cenv of
            CompareVerifiedOnly -> evaluateVerified
            CompareExploratory -> evaluate
       in either (Left . CardEvaluationFailed (cpCardId p)) (\e -> Right (p, e)) (run (ceEval cenv) p ledger)
    toComparison months (p, e) =
      CardComparison
        { cmpCardId = cpCardId p
        , cmpDisplayName = cpDisplayName p
        , cmpStatus = cpStatus p
        , cmpGrossRewards = evGrossRewards e
        , cmpDiscounts = evDiscounts e
        , cmpCashback = evCashback e
        , cmpCardFees = evCardFees e
        , cmpForeignFees = evForeignFees e
        , cmpNetValue = evNetCardValue e
        , cmpMonthlyEquivalent = Money (moneyCurrency (evNetCardValue e)) (moneyMinorUnits (evNetCardValue e) `quot` fromIntegral (max 1 months))
        , cmpAssumptions = cpAssumptions p
        , cmpExplanation = explainEvaluation p e
        , cmpEvaluation = e
        }
    summaryLines cards advantage =
      [ ExplanationLine "card" (cmpDisplayName c <> ": gross " <> renderMoney (cmpGrossRewards c) <> ", fees " <> renderMoney (feesOf c) <> ", net " <> renderMoney (cmpNetValue c) <> ".")
      | c <- cards
      ]
        <> case (cards, advantage) of
          (w : r : _, Just adv)
            | isZeroMoney adv -> [ExplanationLine "verdict" ("Tie between " <> cmpDisplayName w <> " and " <> cmpDisplayName r <> ".")]
            | otherwise -> [ExplanationLine "verdict" ("Difference: " <> cmpDisplayName w <> " +" <> renderMoney adv <> " over " <> cmpDisplayName r <> ".")]
          _ -> []
    feesOf c = Money (moneyCurrency (cmpNetValue c)) (moneyMinorUnits (cmpCardFees c) + moneyMinorUnits (cmpForeignFees c))
