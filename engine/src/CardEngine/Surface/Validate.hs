-- | Structural and reference validation of a parsed Surface spec
-- (ARCHITECTURE.md §23: structural validation → reference validation).
--
-- Semantic validation (currencies, tiers, selection policies, ...) and
-- normalisation live in the compiler.
module CardEngine.Surface.Validate
  ( validateSurface
  , collectUnresolved
  , referencedSourceIds
  ) where

import CardEngine.Compile.Error
import CardEngine.Surface.Json (Resolved (..))
import CardEngine.Surface.Types
import CardEngine.Types.Ids
import CardEngine.Types.Predicate (TxPredicate, predicateReferences)
import CardEngine.Types.Provenance (Provenance (..), SourceRef (..))
import CardEngine.Types.Time (Period (..))
import CardEngine.Version (surfaceDslVersion)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)

-- | All structural/reference errors of a spec (empty list = passes this
-- stage). Unresolved values are *not* errors at this stage; see
-- 'collectUnresolved'.
validateSurface :: SurfaceCard -> [CompileError]
validateSurface c =
  versionErrors
    <> duplicateErrors
    <> referenceErrors
  where
    versionErrors =
      [mkError (SpecPath ["dsl_version"]) (UnsupportedDslVersion (scDslVersion c) surfaceDslVersion) | scDslVersion c /= surfaceDslVersion]

    duplicateErrors =
      dupes (SpecPath ["sources"]) (map (unSourceId . srcId) (scSources c))
        <> dupes (SpecPath ["merchant_groups"]) (map (unMerchantGroupId . smgId) (scMerchantGroups c))
        <> dupes (SpecPath ["spend_metrics"]) (map (unMetricId . smId) (scSpendMetrics c))
        <> dupes (SpecPath ["benefit_pools"]) (map (unPoolId . spId) (scBenefitPools c))
        <> dupes (SpecPath ["benefits"]) (map (unRuleId . sbId) (scBenefits c))
        <> dupes (SpecPath ["fees"]) (map (unFeeId . sfId) (scFees c))
        <> dupes (SpecPath ["unmodeled_clauses"]) (map ucId (scUnmodeledClauses c))
        <> dupes (SpecPath ["card", "points"]) (map (unPointsId . spoId) (cmPoints (scCard c)))

    groupIds = Set.fromList (map smgId (scMerchantGroups c))
    metricIds = Set.fromList (map smId (scSpendMetrics c))
    poolIds = Set.fromList (map spId (scBenefitPools c))
    ruleIds = Set.fromList (map sbId (scBenefits c))
    sourceIds = Set.fromList (map srcId (scSources c))

    referenceErrors =
      concatMap metricRefs (scSpendMetrics c)
        <> concatMap poolRefs (scBenefitPools c)
        <> concatMap benefitRefs (scBenefits c)
        <> concatMap feeRefs (scFees c)
        <> concatMap groupProv (scMerchantGroups c)
        <> concatMap clauseProv (scUnmodeledClauses c)
        <> provRefs (SpecPath ["card"]) (cmProvenance (scCard c))
        <> concat [provRefs (SpecPath ["card", "points", unPointsId (spoId pt)]) (spoProvenance pt) | pt <- cmPoints (scCard c)]

    metricRefs m =
      let p = SpecPath ["spend_metrics", unMetricId (smId m)]
       in predicateRefs (p /. "include") (smInclude m)
            <> predicateRefs (p /. "exclude") (smExclude m)
            <> provRefs p (smProvenance m)

    poolRefs pool =
      let p = SpecPath ["benefit_pools", unPoolId (spId pool)]
       in capacityRefs (p /. "capacity") (spCapacity pool)
            <> allocationRefs (p /. "allocation") (spAllocation pool)
            <> provRefs p (spProvenance pool)

    capacityRefs p = \case
      Resolved (CapacityTiered metric _) | not (Set.member metric metricIds) -> [mkError (p /. "tiered" /. "metric") (UnknownSpendMetric metric)]
      _ -> []

    allocationRefs p = \case
      Just (Resolved (AllocByRulePriority rs)) -> [mkError (p /. "by_rule_priority") (UnknownRuleReference r) | r <- rs, not (Set.member r ruleIds)]
      _ -> []

    benefitRefs b =
      let p = SpecPath ["benefits", unRuleId (sbId b)]
       in predicateRefs (p /. "when") (Just (sbWhen b))
            <> [mkError (p /. "consumes_pool") (UnknownPoolReference pool) | Just pool <- [sbConsumesPool b], not (Set.member pool poolIds)]
            <> [mkError (p /. "exclusive_with") (UnknownRuleReference r) | r <- sbExclusiveWith b, not (Set.member r ruleIds)]
            <> [mkError (p /. "exclusive_with") (ExclusiveWithSelf (sbId b)) | sbId b `elem` sbExclusiveWith b]
            <> [mkError (p /. "requires" /. "metric_at_least" /. "metric") (UnknownSpendMetric m) | Just (RequireMetricAtLeast m _) <- [sbRequires b], not (Set.member m metricIds)]
            <> [ mkError (p /. "reward" /. key /. "metric") (UnknownSpendMetric m)
               | Resolved r <- [sbReward b]
               , (key, m) <- case r of
                   RewardPercentageOffByMetric mid _ -> [("percentage_off_by_metric", mid)]
                   RewardPointsRateByMetric _ mid _ -> [("points_rate_by_metric", mid)]
                   _ -> []
               , not (Set.member m metricIds)
               ]
            <> [ mkError (p /. "limits" /. "per_period_transaction_amount" /. "max" /. "tiered" /. "metric") (UnknownSpendMetric m)
               | c <- maybe [] slPerPeriodTransactionAmount (sbLimits b)
               , Resolved (SurfaceSpendMaxTiered m _) <- [sscMax c]
               , not (Set.member m metricIds)
               ]
            <> [ mkError (p /. "limits" /. "eligible_transactions" /. "max_count" /. "tiered" /. "metric") (UnknownSpendMetric m)
               | cl <- maybe [] slEligibleTransactions (sbLimits b)
               , Resolved (CountTiered m _) <- [sclMaxCount cl]
               , not (Set.member m metricIds)
               ]
            <> provRefs p (sbProvenance b)

    feeRefs f =
      let p = SpecPath ["fees", unFeeId (sfId f)]
       in predicateRefs (p /. "applies_to") (sfAppliesTo f)
            <> [mkError (p /. "waived_when" /. "metric_at_least" /. "metric") (UnknownSpendMetric m) | Just (RequireMetricAtLeast m _) <- [sfWaivedWhen f], not (Set.member m metricIds)]
            <> provRefs p (sfProvenance f)

    groupProv g = provRefs (SpecPath ["merchant_groups", unMerchantGroupId (smgId g)]) (smgProvenance g)
    clauseProv u = provRefs (SpecPath ["unmodeled_clauses", ucId u]) (ucProvenance u)

    predicateRefs :: SpecPath -> Maybe TxPredicate -> [CompileError]
    predicateRefs p mp =
      [ mkError p (UnknownMerchantGroupReference g)
      | Just pr <- [mp]
      , g <- Set.toList (predicateReferences pr)
      , not (Set.member g groupIds)
      ]

    provRefs :: SpecPath -> [Provenance] -> [CompileError]
    provRefs p provs =
      [mkError (p /. "provenance") (UnknownSourceReference (provSource pv)) | pv <- provs, not (Set.member (provSource pv) sourceIds)]

periodKey :: Period -> Text
periodKey = \case
  CalendarMonth -> "calendar_month"
  CalendarDay -> "calendar_day"

dupes :: SpecPath -> [Text] -> [CompileError]
dupes p = go Set.empty
  where
    go _ [] = []
    go seen (x : xs)
      | Set.member x seen = mkError p (DuplicateIdentifier x) : go seen xs
      | otherwise = go (Set.insert x seen) xs

-- | Every unresolved value in the spec with its path. A spec with any
-- unresolved *material* value compiles only with explicit assumptions.
collectUnresolved :: SurfaceCard -> [CompileError]
collectUnresolved c =
  cardLevel <> concatMap metricLevel (scSpendMetrics c) <> concatMap poolLevel (scBenefitPools c) <> concatMap benefitLevel (scBenefits c) <> concatMap feeLevel (scFees c)
  where
    u p = \case
      Just (Unresolved r) -> [mkError p (UnresolvedSourceValue r)]
      _ -> []
    cardLevel =
      let p = SpecPath ["card"]
          rp = cmReversalPolicy (scCard c)
       in u (p /. "date_basis") (cmDateBasis (scCard c))
            <> u (p /. "benefit_stacking") (cmBenefitStacking (scCard c))
            <> u (p /. "reversal_policy" /. "same_period") (srpSamePeriod =<< rp)
            <> u (p /. "reversal_policy" /. "later_period") (srpLaterPeriod =<< rp)
            <> concat [u (p /. "points" /. unPointsId (spoId pt) /. "value_per_point") (Just (spoValuePerPoint pt)) | pt <- cmPoints (scCard c)]
    metricLevel m =
      let p = SpecPath ["spend_metrics", unMetricId (smId m)]
       in u (p /. "window") (Just (smWindow m))
            <> u (p /. "date_basis") (smDateBasis m)
            <> u (p /. "domestic_date_basis") (smDomesticDateBasis m)
            <> u (p /. "overseas_date_basis") (smOverseasDateBasis m)
            <> u (p /. "refund_policy") (smRefundPolicy m)
    poolLevel pool =
      let p = SpecPath ["benefit_pools", unPoolId (spId pool)]
       in u (p /. "capacity") (Just (spCapacity pool)) <> u (p /. "allocation") (spAllocation pool)
    benefitLevel b =
      let p = SpecPath ["benefits", unRuleId (sbId b)]
          lim = sbLimits b
       in u (p /. "reward") (Just (sbReward b))
            <> u (p /. "limits" /. "per_transaction_reward") (slPerTransactionReward =<< lim)
            <> u (p /. "limits" /. "per_period_reward" /. "max") (spcMax <$> (slPerPeriodReward =<< lim))
            <> concat
              [ u (base /. "max") (Just (sscMax c))
              | let caps = maybe [] slPerPeriodTransactionAmount lim
              , c <- caps
              , let base0 = p /. "limits" /. "per_period_transaction_amount"
                    base = if length caps > 1 then base0 /. periodKey (sscPeriod c) else base0
              ]
            <> concat
              [ u (base /. "max_count") (Just (sclMaxCount cl))
                  <> u (base /. "selection") (sclSelection cl)
              | let cls = maybe [] slEligibleTransactions lim
              , cl <- cls
              , let base0 = p /. "limits" /. "eligible_transactions"
                    base = if length cls > 1 then base0 /. periodKey (sclPeriod cl) else base0
              ]
            <> u (p /. "requires" /. "metric_at_least" /. "amount") ((\(RequireMetricAtLeast _ a) -> a) <$> sbRequires b)
    feeLevel f =
      let p = SpecPath ["fees", unFeeId (sfId f)]
       in u (p /. "amount") (sfAmount f)
            <> u (p /. "rate") (sfRate f)
            <> u (p /. "waived_when" /. "metric_at_least" /. "amount") ((\(RequireMetricAtLeast _ a) -> a) <$> sfWaivedWhen f)

-- | Source ids referenced by any provenance entry.
referencedSourceIds :: SurfaceCard -> Set SourceId
referencedSourceIds c =
  Set.fromList
    $ map provSource
    $ cmProvenance (scCard c)
      <> concatMap smgProvenance (scMerchantGroups c)
      <> concatMap smProvenance (scSpendMetrics c)
      <> concatMap spProvenance (scBenefitPools c)
      <> concatMap sbProvenance (scBenefits c)
      <> concatMap sfProvenance (scFees c)
      <> concatMap ucProvenance (scUnmodeledClauses c)
