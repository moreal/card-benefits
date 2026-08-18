-- | Evaluation result (ARCHITECTURE.md §15, §48).
module CardEngine.Eval.Result
  ( PoolUsage (..)
  , PeriodSummary (..)
  , EvalMeta (..)
  , Evaluation (..)
  ) where

import CardEngine.Core.Program (AppliedAssumption)
import CardEngine.Eval.Trace (TraceEvent)
import CardEngine.Types.Ids
import CardEngine.Types.Money (Money)
import CardEngine.Types.Provenance (VerificationStatus)
import CardEngine.Types.Time (MonthKey)
import Data.Aeson (FromJSON (..), ToJSON (..), object, withObject, (.:), (.=))
import Data.Map.Strict (Map)
import Data.Text (Text)

data PoolUsage = PoolUsage
  { puPool :: PoolId
  , puUsed :: Money
  , puCapacity :: Money
  }
  deriving stock (Eq, Show)

instance ToJSON PoolUsage where
  toJSON u = object ["pool_id" .= puPool u, "used" .= puUsed u, "capacity" .= puCapacity u]

instance FromJSON PoolUsage where
  parseJSON = withObject "PoolUsage" $ \o -> PoolUsage <$> o .: "pool_id" <*> o .: "used" <*> o .: "capacity"

data PeriodSummary = PeriodSummary
  { psPeriod :: MonthKey
  , psGrossRewards :: Money
  -- ^ Discounts + cashback + points valued at the programme's declared value.
  , psDiscounts :: Money
  , psCashback :: Money
  , psPoints :: Map PointsId Integer
  -- ^ Points earned per programme (in points, not won).
  , psRuleTotals :: Map RuleId Money
  -- ^ Per-rule totals in the rule's own currency (won or points).
  , psPools :: [PoolUsage]
  }
  deriving stock (Eq, Show)

instance ToJSON PeriodSummary where
  toJSON p =
    object
      [ "period" .= psPeriod p
      , "gross_rewards" .= psGrossRewards p
      , "discounts" .= psDiscounts p
      , "cashback" .= psCashback p
      , "points" .= psPoints p
      , "rule_totals" .= psRuleTotals p
      , "pools" .= psPools p
      ]

data EvalMeta = EvalMeta
  { emEngineVersion :: Text
  , emSurfaceDslVersion :: Int
  , emCoreSemanticsVersion :: Int
  , emCardProgramVersion :: Text
  , emCardId :: CardId
  , emVerificationStatus :: VerificationStatus
  , emSourceSnapshotIds :: [SourceId]
  , emAssumptions :: [AppliedAssumption]
  , emAnalysisPeriod :: (MonthKey, MonthKey)
  , emLedgerHash :: Text
  , emFxSnapshotIds :: [Text]
  }
  deriving stock (Eq, Show)

instance ToJSON EvalMeta where
  toJSON m =
    object
      [ "engine_version" .= emEngineVersion m
      , "surface_dsl_version" .= emSurfaceDslVersion m
      , "core_semantics_version" .= emCoreSemanticsVersion m
      , "card_program_version" .= emCardProgramVersion m
      , "card_id" .= emCardId m
      , "verification_status" .= emVerificationStatus m
      , "source_snapshot_ids" .= emSourceSnapshotIds m
      , "assumptions" .= emAssumptions m
      , "analysis_period" .= object ["from" .= fst (emAnalysisPeriod m), "to" .= snd (emAnalysisPeriod m)]
      , "scenario_hash" .= emLedgerHash m
      , "fx_snapshot_ids" .= emFxSnapshotIds m
      ]

data Evaluation = Evaluation
  { evGrossRewards :: Money
  -- ^ Discounts + cashback + points valued at each programme's declared
  -- value per point (an explicit card fact or assumption, never a guess).
  , evDiscounts :: Money
  , evCashback :: Money
  , evPointsEarned :: Map PointsId Integer
  , evPointsValue :: Money
  , evCardFees :: Money
  , evForeignFees :: Money
  , evNetCardValue :: Money
  , evPeriods :: [PeriodSummary]
  , evTrace :: [TraceEvent]
  , evMeta :: EvalMeta
  }
  deriving stock (Eq, Show)

instance ToJSON Evaluation where
  toJSON e =
    object
      [ "gross_rewards" .= evGrossRewards e
      , "discounts" .= evDiscounts e
      , "cashback" .= evCashback e
      , "points_earned" .= evPointsEarned e
      , "points_value" .= evPointsValue e
      , "card_fees" .= evCardFees e
      , "foreign_fees" .= evForeignFees e
      , "net_card_value" .= evNetCardValue e
      , "periods" .= evPeriods e
      , "trace" .= evTrace e
      , "meta" .= evMeta e
      ]
