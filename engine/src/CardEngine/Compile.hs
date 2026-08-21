-- | Surface → Core compiler (ARCHITECTURE.md §23):
--
-- > Surface AST → structural validation → reference validation
-- >             → semantic validation → normalisation → Core Program
--
-- Unresolved material values are compile errors unless the caller supplies
-- an explicit assumption for exactly that path; every applied assumption is
-- recorded in the program and echoed in evaluation traces (§24).
module CardEngine.Compile
  ( Assumption (..)
  , CompileOptions (..)
  , defaultCompileOptions
  , compile
  , compileYaml
  , compileJson
  , specHash
  ) where

import CardEngine.Compile.Error
import CardEngine.Core.Program
import CardEngine.Surface.Json (Resolved (..))
import CardEngine.Surface.Parse (parseSurfaceJson, parseSurfaceYaml)
import CardEngine.Surface.Types
import CardEngine.Surface.Validate (validateSurface)
import CardEngine.Types.Ids
import CardEngine.Types.Money
import CardEngine.Types.Predicate (MerchantGroups (..), TxPredicate (..), predicateMoney)
import CardEngine.Types.Provenance
import CardEngine.Types.Time
import CardEngine.Types.Transaction (TransactionGeography (..))
import CardEngine.Version (compilerVersion, coreSemanticsVersion, surfaceDslVersion)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson (FromJSON (..), ToJSON (..), Value, encode, object, withObject, (.:), (.:?), (.=))
import Data.Aeson.Types (parseEither)
import Data.ByteString (ByteString)
import Data.ByteString.Base16 qualified as B16
import Data.ByteString.Lazy qualified as BL
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8)

-- ---------------------------------------------------------------------------
-- Assumptions

-- | Caller-supplied value for an unresolved path. Only applies to a path that
-- is actually unresolved; stale assumptions are errors.
data Assumption = Assumption
  { asPath :: SpecPath
  , asValue :: Value
  , asNote :: Maybe Text
  }
  deriving stock (Eq, Show)

instance FromJSON Assumption where
  parseJSON = withObject "Assumption" $ \o ->
    Assumption <$> (SpecPath . T.splitOn "." <$> o .: "path") <*> o .: "value" <*> o .:? "note"

instance ToJSON Assumption where
  toJSON a = object ["path" .= asPath a, "value" .= asValue a, "note" .= asNote a]

newtype CompileOptions = CompileOptions
  { coAssumptions :: [Assumption]
  }
  deriving stock (Eq, Show)

defaultCompileOptions :: CompileOptions
defaultCompileOptions = CompileOptions []

-- ---------------------------------------------------------------------------
-- Error-accumulating applicative

newtype V a = V (Either [CompileError] a)

instance Functor V where
  fmap f (V e) = V (fmap f e)

instance Applicative V where
  pure = V . Right
  V (Left e1) <*> V (Left e2) = V (Left (e1 <> e2))
  V (Left e) <*> V (Right _) = V (Left e)
  V (Right _) <*> V (Left e) = V (Left e)
  V (Right f) <*> V (Right x) = V (Right (f x))

failV :: SpecPath -> CompileErrorKind -> V a
failV p k = V (Left [mkError p k])

-- | Attach independent checks (errors only) to a computation.
checks :: [CompileError] -> V a -> V a
checks [] v = v
checks es (V (Left more)) = V (Left (es <> more))
checks es (V (Right _)) = V (Left es)

runV :: V a -> Either [CompileError] a
runV (V e) = e

-- ---------------------------------------------------------------------------
-- Resolution context

data Ctx = Ctx
  { ctxAssumptions :: Map SpecPath Assumption
  , ctxCurrency :: Currency
  , ctxPoints :: Set.Set PointsId
  }

type Applied = [AppliedAssumption]

-- | Resolve a possibly-unresolved value, applying an assumption if one was
-- supplied for exactly this path.
resolve :: FromJSON a => Ctx -> SpecPath -> Resolved a -> V (a, Applied)
resolve ctx path = \case
  Resolved a -> pure (a, [])
  Unresolved reason -> case Map.lookup path (ctxAssumptions ctx) of
    Nothing -> failV path (UnresolvedSourceValue reason)
    Just assumption -> case parseEither parseJSON (asValue assumption) of
      Left err -> failV path (AssumptionDoesNotApply (T.pack ("assumption value does not parse: " <> err)))
      Right a -> pure (a, [AppliedAssumption path (asValue assumption) reason (asNote assumption)])

resolveMaybe :: FromJSON a => Ctx -> SpecPath -> Maybe (Resolved a) -> V (Maybe a, Applied)
resolveMaybe _ _ Nothing = pure (Nothing, [])
resolveMaybe ctx path (Just r) = (\(a, as) -> (Just a, as)) <$> resolve ctx path r

-- ---------------------------------------------------------------------------
-- Entry points

compileYaml :: CompileOptions -> ByteString -> Either [CompileError] CoreProgram
compileYaml opts bs = either (Left . pure) (compile opts) (parseSurfaceYaml bs)

compileJson :: CompileOptions -> BL.ByteString -> Either [CompileError] CoreProgram
compileJson opts bs = either (Left . pure) (compile opts) (parseSurfaceJson bs)

compile :: CompileOptions -> SurfaceCard -> Either [CompileError] CoreProgram
compile opts card = do
  case validateSurface card of
    [] -> Right ()
    errs -> Left errs
  let ctx =
        Ctx
          { ctxAssumptions = Map.fromList [(asPath a, a) | a <- coAssumptions opts]
          , ctxCurrency = cmBillingCurrency (scCard card)
          , ctxPoints = Set.fromList (map spoId (cmPoints (scCard card)))
          }
  (program, applied) <- runV (compileWith ctx card)
  -- exclusive_with is only meaningful when the card stacks benefits; under
  -- exclusive_first_rewarded it would be dead configuration. Only the rules
  -- that declared the relation are flagged (not their closure partners).
  case [b | cpStacking program == ExclusiveFirstRewarded, b <- scBenefits card, not (null (sbExclusiveWith b))] of
    [] -> Right ()
    offending -> Left [mkError (SpecPath ["benefits", unRuleId (sbId b), "exclusive_with"]) (ExclusiveWithoutStackable (sbId b)) | b <- offending]
  let usedPaths = Set.fromList (map aaPath applied)
      unused = [a | a <- coAssumptions opts, not (Set.member (asPath a) usedPaths)]
  case unused of
    [] -> Right program
    _ -> Left [mkError (asPath a) (AssumptionDoesNotApply "no unresolved value at this path") | a <- unused]

-- | SHA-256 (hex) of the canonical JSON encoding of the Surface spec.
specHash :: SurfaceCard -> Text
specHash = decodeUtf8 . B16.encode . SHA256.hashlazy . encode

-- ---------------------------------------------------------------------------
-- Compilation proper

data MetaC = MetaC
  { mcDateBasis :: (DateBasis, Bool)
  , mcStacking :: BenefitStacking
  , mcReversal :: ReversalPolicy
  , mcPoints :: [PointsDefinition]
  }

compileWith :: Ctx -> SurfaceCard -> V (CoreProgram, Applied)
compileWith ctx card =
  build
    <$> compileMeta ctx meta
    <*> traverse (compileMetric ctx) (scSpendMetrics card)
    <*> traverse (compilePool ctx consumersOf consumerCurrency) (scBenefitPools card)
    <*> traverse (compileRule ctx card) (scBenefits card)
    <*> traverse (compileFee ctx) (scFees card)
  where
    meta = scCard card
    consumersOf pid = [sbId b | b <- scBenefits card, sbConsumesPool b == Just pid]
    -- currency a rule pays in, when its reward is resolved (points → POINTS:<id>)
    consumerCurrency rid = case [sbReward b | b <- scBenefits card, sbId b == rid] of
      (Resolved r : _) -> Just (surfaceRewardCurrency (ctxCurrency ctx) r)
      _ -> Nothing

    build (metaC, metaAs) metrics pools rules fees =
      let applied = metaAs <> concatMap snd metrics <> concatMap snd pools <> concatMap snd rules <> concatMap snd fees
          program =
            CoreProgram
              { cpCardId = cmId meta
              , cpDisplayName = cmDisplayName meta
              , cpIssuer = cmIssuer meta
              , cpBillingCurrency = cmBillingCurrency meta
              , cpTimezone = cmTimezone meta
              , cpDateBasis = fst (mcDateBasis metaC)
              , cpDateBasisExplicit = snd (mcDateBasis metaC)
              , cpStacking = mcStacking metaC
              , cpReversalPolicy = mcReversal metaC
              , cpPoints = Map.fromList [(pdId d, d) | d <- mcPoints metaC]
              , cpMerchantGroups = MerchantGroups (Map.fromList [(smgId g, Set.fromList (smgMembers g)) | g <- scMerchantGroups card])
              , cpMetrics = Map.fromList [(metricId m, m) | (m, _) <- metrics]
              , cpPools = Map.fromList [(bpId p, p) | (p, _) <- pools]
              , cpRules = map fst rules
              , cpFees = map fst fees
              , cpSources = scSources card
              , cpUnmodeledClauses = scUnmodeledClauses card
              , cpAssumptions = sortOn aaPath applied
              , cpStatus = verificationStatus card applied
              , cpVersion =
                  ProgramVersion
                    { pvSurfaceDslVersion = surfaceDslVersion
                    , pvCompilerVersion = compilerVersion
                    , pvCoreSemanticsVersion = coreSemanticsVersion
                    , pvSourceSnapshotIds = [srcId s | s <- scSources card, isJust (srcContentHash s)]
                    , pvSpecHash = specHash card
                    , pvEffectiveFrom = cmEffectiveFrom meta
                    , pvEffectiveUntil = cmEffectiveUntil meta
                    }
              }
       in (program, applied)

-- Card-level semantics -------------------------------------------------------

compileMeta :: Ctx -> CardMeta -> V (MetaC, Applied)
compileMeta ctx meta =
  build
    <$> resolveMaybe ctx (p /. "date_basis") (cmDateBasis meta)
    <*> resolveMaybe ctx (p /. "benefit_stacking") (cmBenefitStacking meta)
    <*> resolveMaybe ctx (p /. "reversal_policy" /. "same_period") (srpSamePeriod =<< cmReversalPolicy meta)
    <*> resolveMaybe ctx (p /. "reversal_policy" /. "later_period") (srpLaterPeriod =<< cmReversalPolicy meta)
    <*> traverse pointsDef (cmPoints meta)
  where
    p = SpecPath ["card"]
    pointsDef pt =
      let path = p /. "points" /. unPointsId (spoId pt) /. "value_per_point"
       in resolve ctx path (spoValuePerPoint pt) `andThen` \v ->
            checks (currencyErrors ctx path [v] <> negativeErrors path [v]) (pure (PointsDefinition (spoId pt) (spoDisplayName pt) v (spoProvenance pt)))
    build (db, a1) (st, a2) (same, a3) (later, a4) pts =
      ( MetaC
          { -- engine default: occurred date; only chronological rules need
            -- the source to have stated it (checked in compileRule).
            mcDateBasis = maybe (OccurredDate, False) (,True) db
          , mcStacking = maybe Stackable id st
          , mcReversal = ReversalPolicy same later
          , mcPoints = map fst pts
          }
      , a1 <> a2 <> a3 <> a4 <> concatMap snd pts
      )

-- Spend metrics --------------------------------------------------------------

compileMetric :: Ctx -> SurfaceMetric -> V (SpendMetric, Applied)
compileMetric ctx m =
  checks (predicateCurrencyErrors ctx (p /. "include") (smInclude m) <> predicateCurrencyErrors ctx (p /. "exclude") (smExclude m)) $
    build
      <$> resolve ctx (p /. "window") (smWindow m)
      <*> bases
      <*> resolveMaybe ctx (p /. "refund_policy") (smRefundPolicy m)
  where
    p = SpecPath ["spend_metrics", unMetricId (smId m)]
    bases :: V ((DateBasis, DateBasis), Applied)
    bases = case (smDateBasis m, smDomesticDateBasis m, smOverseasDateBasis m) of
      (Just single, Nothing, Nothing) -> (\(b, as) -> ((b, b), as)) <$> resolve ctx (p /. "date_basis") single
      (Nothing, Just dom, Just ovs) ->
        (\(d, a1) (o, a2) -> ((d, o), a1 <> a2))
          <$> resolve ctx (p /. "domestic_date_basis") dom
          <*> resolve ctx (p /. "overseas_date_basis") ovs
      (Nothing, Nothing, Nothing) -> failV p MissingMetricDateBasis
      (Nothing, _, _) -> failV p MissingMetricDateBasis
      _ -> failV p ConflictingMetricDateBasis
    build (window, a1) ((dom, ovs), a2) (refund, a3) =
      ( SpendMetric
          { metricId = smId m
          , metricDisplayName = smDisplayName m
          , metricWindow = window
          , metricDomesticBasis = dom
          , metricOverseasBasis = ovs
          , metricPredicate = normalisePredicate (smInclude m) (smExclude m)
          , metricRefundPolicy = refund
          , metricProvenance = smProvenance m
          }
      , a1 <> a2 <> a3
      )

-- | @include AND NOT exclude@, dropping trivial parts.
normalisePredicate :: Maybe TxPredicate -> Maybe TxPredicate -> TxPredicate
normalisePredicate inc exc = case (inc, exc) of
  (Nothing, Nothing) -> AllOf []
  (Just i, Nothing) -> i
  (Nothing, Just e) -> Not e
  (Just i, Just e) -> AllOf [i, Not e]

-- Pools -----------------------------------------------------------------------

compilePool :: Ctx -> (PoolId -> [RuleId]) -> (RuleId -> Maybe Currency) -> SurfacePool -> V (BenefitPool, Applied)
compilePool ctx consumersOf consumerCurrency pool =
  build
    <$> (resolve ctx (p /. "capacity") (spCapacity pool) `andThen` compileCapacity ctx (p /. "capacity") poolCurrencyErrors)
    <*> allocation
  where
    p = SpecPath ["benefit_pools", unPoolId (spId pool)]
    consumers = consumersOf (spId pool)
    -- every consumer must pay in the pool's currency
    poolCurrencyErrors poolCur =
      [ mkError (p /. "capacity") (PoolCurrencyMismatch (spId pool) poolCur rc)
      | rid <- consumers
      , Just rc <- [consumerCurrency rid]
      , rc /= poolCur
      ]
    allocation :: V (PoolAllocationPolicy, Applied)
    allocation = case spAllocation pool of
      Nothing
        | length consumers <= 1 -> pure (ByTransactionChronology, [])
        | otherwise -> failV (p /. "allocation") (AmbiguousPoolAllocation (spId pool) consumers)
      Just r ->
        resolve ctx (p /. "allocation") r `andThen` \case
          AllocByTransactionChronology -> pure ByTransactionChronology
          AllocByRulePriority rs
            | all (`elem` rs) consumers -> pure (ByRulePriority rs)
            | otherwise -> failV (p /. "allocation") (AmbiguousPoolAllocation (spId pool) [c | c <- consumers, c `notElem` rs])
    build (cap, a1) (alloc, a2) =
      ( BenefitPool
          { bpId = spId pool
          , bpDisplayName = spDisplayName pool
          , bpPeriod = spPeriod pool
          , bpCapacity = cap
          , bpAllocation = alloc
          , bpProvenance = spProvenance pool
          }
      , a1 <> a2
      )

-- | Chain a resolution with a further validation of the resolved value.
andThen :: V (a, Applied) -> (a -> V b) -> V (b, Applied)
andThen (V (Left e)) _ = V (Left e)
andThen (V (Right (a, as))) k = (\b -> (b, as)) <$> k a

-- | Capacity is in the billing currency or in a points currency; tier bounds
-- are always metric-space (billing currency).
compileCapacity :: Ctx -> SpecPath -> (Currency -> [CompileError]) -> SurfaceCapacity -> V PoolCapacity
compileCapacity ctx p consumerChecks = \case
  CapacityFixed m -> checks (capacityCurrencyErrors (p /. "fixed") [m] <> negativeErrors (p /. "fixed") [m] <> consumerChecks (moneyCurrency m)) (pure (FixedCapacity m))
  CapacityTiered metric tiers ->
    checks (currencyErrors ctx tp (concatMap tierBounds tiers) <> capacityCurrencyErrors tp (map stValue tiers) <> tierErrors tp tiers <> concatMap (consumerChecks . moneyCurrency . stValue) (take 1 tiers)) $
      pure (TieredCapacity metric [Tier (stMinInclusive t) (stMaxExclusive t) (stValue t) | t <- tiers])
    where
      tp = p /. "tiered" /. "tiers"
      tierBounds t = stMinInclusive t : maybe [] pure (stMaxExclusive t)
  where
    -- billing currency or any points currency, but all values in one currency
    capacityCurrencyErrors path ms = case ms of
      [] -> []
      (m0 : _) ->
        [mkError path (CurrencyMismatchError (moneyCurrency m0) (moneyCurrency m)) | m <- ms, moneyCurrency m /= moneyCurrency m0]
          <> [mkError path (CurrencyMismatchError (ctxCurrency ctx) (moneyCurrency m0)) | not (isBillingOrPoints (moneyCurrency m0))]
    isBillingOrPoints c = c == ctxCurrency ctx || isPointsCurrency c

-- | Tiers must be non-empty, ascending, contiguous, open-ended, with
-- non-negative values.
tierErrors :: SpecPath -> [SurfaceTier] -> [CompileError]
tierErrors p tiers = map (mkError p . InvalidTiers) problems
  where
    problems =
      [TiersEmpty | null tiers]
        <> [TierNegativeValue | any (isNegativeMoney . stValue) tiers]
        <> [TiersNotOpenEnded | not (null tiers), isJust (stMaxExclusive (last tiers))]
        <> concat (zipWith pairProblem tiers (drop 1 tiers))
        <> [TiersNotAscending | any (\t -> maybe False (\hi -> minor hi <= minor (stMinInclusive t)) (stMaxExclusive t)) tiers]
    minor = moneyMinorUnits
    pairProblem a b = case stMaxExclusive a of
      Nothing -> [TiersOverlap] -- an open-ended tier followed by another tier
      Just hi
        | minor hi == minor (stMinInclusive b) -> []
        | minor hi < minor (stMinInclusive b) -> [TiersGap]
        | otherwise -> [TiersOverlap]

-- Rules -----------------------------------------------------------------------

compileRule :: Ctx -> SurfaceCard -> SurfaceBenefit -> V (BenefitRule, Applied)
compileRule ctx card b =
  checks (predicateCurrencyErrors ctx (p /. "when") (Just (sbWhen b))) $
    ( build
        <$> (resolve ctx (p /. "reward") (sbReward b) `andThen` compileReward ctx (p /. "reward"))
        <*> (resolveMaybe ctx lp1 (slPerTransactionReward =<< lim) `andThen` checkCap lp1)
        <*> periodCap
        <*> spendCap
        <*> countLimits
        <*> gate
    )
      `andThen` \rule -> checks (selectionPolicyErrors rule) (pure rule)
  where
    p = SpecPath ["benefits", unRuleId (sbId b)]
    lim = sbLimits b
    lp1 = p /. "limits" /. "per_transaction_reward"

    -- caps are in the currency the rule pays in (billing, or the points programme)
    payCurrency = case sbReward b of
      Resolved r -> surfaceRewardCurrency (ctxCurrency ctx) r
      Unresolved _ -> ctxCurrency ctx
    capCurrencyErrors path ms = [mkError path (CurrencyMismatchError payCurrency (moneyCurrency m)) | m <- ms, moneyCurrency m /= payCurrency]

    checkCap path = \case
      Nothing -> pure Nothing
      Just m -> checks (capCurrencyErrors path [m] <> negativeErrors path [m]) (pure (Just m))

    periodCap :: V (Maybe PeriodCap, Applied)
    periodCap = case slPerPeriodReward =<< lim of
      Nothing -> pure (Nothing, [])
      Just c ->
        let path = p /. "limits" /. "per_period_reward" /. "max"
         in resolve ctx path (spcMax c) `andThen` \m ->
              checks (capCurrencyErrors path [m] <> negativeErrors path [m]) (pure (Just (PeriodCap (spcPeriod c) m)))

    -- the cap is on transaction amounts, so it lives in the billing
    -- currency regardless of what the rule pays in (decision 0024); its
    -- maximum may follow a spend metric's tiers (decision 0026)
    spendCap :: V ([SpendCap], Applied)
    spendCap =
      let caps = maybe [] slPerPeriodTransactionAmount lim
          base0 = p /. "limits" /. "per_period_transaction_amount"
          baseFor c = if length caps > 1 then base0 /. periodKey (sscPeriod c) else base0
          periods = map sscPeriod caps
          dupErrs = [mkError base0 (DuplicateSpendCapPeriod (T.pack (show per))) | (i, per) <- zip [0 :: Int ..] periods, per `elem` take i periods]
          one c =
            let path = baseFor c /. "max"
             in resolve ctx path (sscMax c) `andThen` \case
                  SurfaceSpendMaxFixed m ->
                    checks (currencyErrors ctx path [m] <> negativeErrors path [m]) (pure (SpendCap (sscPeriod c) (FixedSpendMax m)))
                  SurfaceSpendMaxTiered mid tiers ->
                    checks
                      ( currencyErrors ctx path (concat [stMinInclusive t : maybe [] pure (stMaxExclusive t) | t <- tiers])
                          <> currencyErrors ctx path (map stValue tiers)
                          <> tierErrors path tiers
                      )
                      (pure (SpendCap (sscPeriod c) (TieredSpendMax mid [Tier (stMinInclusive t) (stMaxExclusive t) (stValue t) | t <- tiers])))
       in checks dupErrs ((\xs -> (map fst xs, concatMap snd xs)) <$> traverse one caps)

    countLimits :: V ([CountLimit], Applied)
    countLimits =
      let cls = maybe [] slEligibleTransactions lim
          base0 = p /. "limits" /. "eligible_transactions"
          -- with several limits, paths carry the period so assumptions can target one of them
          baseFor c = if length cls > 1 then base0 /. periodKey (sclPeriod c) else base0
          -- an unresolved date basis is already reported as unresolved_source_value
          -- (or resolved by an assumption); only a missing field is this error
          dateBasisKnown = case cmDateBasis (scCard card) of
            Just _ -> True
            Nothing -> False
          periods = map sclPeriod cls
          dupErrs = [mkError base0 (DuplicateCountLimitPeriod (T.pack (show per))) | (i, per) <- zip [0 :: Int ..] periods, per `elem` take i periods]
          one c =
            let base = baseFor c
             in (\(n, a1) (sel, a2) -> (CountLimit (sclPeriod c) n sel, a1 <> a2))
                  <$> (resolve ctx (base /. "max_count") (sclMaxCount c) `andThen` compileCountSpec (base /. "max_count"))
                  <*> ( case sclSelection c of
                          Nothing -> failV (base /. "selection") MissingSelectionPolicy
                          Just selR ->
                            resolve ctx (base /. "selection") selR `andThen` \sel ->
                              -- every policy orders or buckets by date:
                              -- chronological directly, the ranked ones for
                              -- tie-breaks and daily buckets (decision 0021)
                              checks [mkError (base /. "selection") MissingDateBasisForChronologicalRule | not dateBasisKnown] (pure sel)
                      )
       in checks dupErrs ((\xs -> (map fst xs, concatMap snd xs)) <$> traverse one cls)

    compileCountSpec path = \case
      CountFixed n -> checks [mkError path (NonPositiveCount n) | n <= 0] (pure (FixedCount n))
      CountTiered mid tiers ->
        checks
          ( currencyErrors ctx path (concat [sctMinInclusive t : maybe [] pure (sctMaxExclusive t) | t <- tiers])
              <> [mkError path (NonPositiveCount (sctCount t)) | t <- tiers, sctCount t < 0]
              <> tierErrors path [SurfaceTier (sctMinInclusive t) (sctMaxExclusive t) (zeroMoney (ctxCurrency ctx)) | t <- tiers]
          )
          (pure (TieredCount mid [CountTier (sctMinInclusive t) (sctMaxExclusive t) (sctCount t) | t <- tiers]))

    gate :: V (Maybe Gate, Applied)
    gate = case sbRequires b of
      Nothing -> pure (Nothing, [])
      Just (RequireMetricAtLeast metric amt) ->
        let path = p /. "requires" /. "metric_at_least" /. "amount"
         in resolve ctx path amt `andThen` \m -> checks (currencyErrors ctx path [m]) (pure (Just (MetricAtLeast metric m)))

    -- cross-field checks on the resolved rule (decision 0021): count limits
    -- must agree on one ranked policy, and highest_reward cannot rank a
    -- reward whose per-transaction value depends on the settlement order
    selectionPolicyErrors rule =
      let path = p /. "limits" /. "eligible_transactions"
          ranked = [clSelection cl | cl <- brCountLimits rule, clSelection cl /= Chronological]
          conflicting = case ranked of
            (s : ss) -> any (/= s) ss
            [] -> False
          periodTotalPpu = case brReward rule of
            PointsPerUnitReward ppu -> ppuAccrual ppu == PeriodTotal
            _ -> False
       in [mkError path (ConflictingSelectionPolicies (brId rule)) | conflicting]
            <> [mkError path (HighestRewardWithPeriodTotalAccrual (brId rule)) | HighestReward `elem` ranked, periodTotalPpu]
            -- a spend cap makes the per-transaction reward depend on the
            -- settlement order, so highest_reward cannot rank it (0024)
            <> [mkError path (HighestRewardWithSpendCap (brId rule)) | HighestReward `elem` ranked, not (null (brSpendCaps rule))]

    -- symmetric closure: A excludes B whether A listed B or B listed A
    exclusiveWith =
      let listed = sbExclusiveWith b
          listedBy = [sbId o | o <- scBenefits card, sbId b `elem` sbExclusiveWith o]
          dedupe seen = \case
            [] -> []
            (x : xs) | x `elem` seen -> dedupe seen xs
            (x : xs) -> x : dedupe (x : seen) xs
       in dedupe [sbId b] (listed <> listedBy)

    build (reward, a1) (perTx, a2) (pcap, a3) (scap, a3b) (cl, a4) (g, a5) =
      ( BenefitRule
          { brId = sbId b
          , brDisplayName = sbDisplayName b
          , brPredicate = sbWhen b
          , brReward = reward
          , brRounding = maybe RoundDown id (sbRounding b)
          , brPerTransactionCap = perTx
          , brPeriodCap = pcap
          , brSpendCaps = scap
          , brCountLimits = cl
          , brGate = g
          , brPool = sbConsumesPool b
          , brExclusiveWith = exclusiveWith
          , brProvenance = sbProvenance b
          }
      , a1 <> a2 <> a3 <> a3b <> a4 <> a5
      )

compileReward :: Ctx -> SpecPath -> SurfaceReward -> V Reward
compileReward ctx p = \case
  RewardPercentageOff r
    | unRate r < 0 || unRate r > 1 -> failV (p /. "percentage_off") (InvalidPercentage r)
    | otherwise -> pure (PercentageOff r)
  RewardFixedDiscount m -> checks (currencyErrors ctx (p /. "fixed_discount") [m] <> negativeErrors (p /. "fixed_discount") [m]) (pure (FixedDiscount m))
  RewardFixedCashback m -> checks (currencyErrors ctx (p /. "fixed_cashback") [m] <> negativeErrors (p /. "fixed_cashback") [m]) (pure (FixedCashback m))
  RewardPercentageOffByAmount tiers ->
    checks (rateTierErrors (p /. "percentage_off_by_amount") tiers) (pure (PercentageOffByAmount (map toTier tiers)))
  RewardPercentageOffByMetric mid tiers ->
    checks (rateTierErrors (p /. "percentage_off_by_metric" /. "tiers") tiers) (pure (PercentageOffByMetric mid (map toTier tiers)))
  RewardPointsRate pid r ->
    checks (pointsErrors (p /. "points_rate") pid <> [mkError (p /. "points_rate") (InvalidPercentage r) | unRate r < 0 || unRate r > 1]) (pure (PointsRate pid r))
  RewardPointsRateByAmount pid tiers ->
    checks (pointsErrors (p /. "points_rate_by_amount") pid <> rateTierErrors (p /. "points_rate_by_amount" /. "tiers") tiers) (pure (PointsRateByAmount pid (map toTier tiers)))
  RewardPointsRateByMetric pid mid tiers ->
    checks (pointsErrors (p /. "points_rate_by_metric") pid <> rateTierErrors (p /. "points_rate_by_metric" /. "tiers") tiers) (pure (PointsRateByMetric pid mid (map toTier tiers)))
  RewardFixedPoints pid n ->
    checks (pointsErrors (p /. "fixed_points") pid <> [mkError (p /. "fixed_points") (NegativeLimit (Money (Points pid) n)) | n < 0]) (pure (FixedPoints pid n))
  RewardPointsPerUnit ppu ->
    checks
      ( pointsErrors (p /. "points_per_unit") (sppPoints ppu)
          <> currencyErrors ctx (p /. "points_per_unit" /. "unit") [sppUnit ppu]
          <> [mkError (p /. "points_per_unit" /. "unit") (NegativeLimit (sppUnit ppu)) | moneyMinorUnits (sppUnit ppu) <= 0]
          <> [mkError (p /. "points_per_unit") (NegativeLimit (Money (Points (sppPoints ppu)) (sppPointsPerUnit ppu))) | sppPointsPerUnit ppu < 0]
      )
      (pure (PointsPerUnitReward (PointsPerUnit (sppPoints ppu) (sppUnit ppu) (sppPointsPerUnit ppu) (sppAccrual ppu) (sppRounding ppu))))
  where
    pointsErrors path pid = [mkError path (UnknownPointsReference pid) | not (Set.member pid (ctxPoints ctx))]
    toTier t = RateTier (srtMinInclusive t) (srtMaxExclusive t) (srtRate t)
    -- bounds are billing-currency amounts; structure rules as for capacity tiers
    rateTierErrors path tiers =
      currencyErrors ctx path (concat [srtMinInclusive t : maybe [] pure (srtMaxExclusive t) | t <- tiers])
        <> [mkError path (InvalidPercentage (srtRate t)) | t <- tiers, unRate (srtRate t) < 0 || unRate (srtRate t) > 1]
        <> tierErrors path [SurfaceTier (srtMinInclusive t) (srtMaxExclusive t) (zeroMoney (ctxCurrency ctx)) | t <- tiers]

-- | Path segment naming a count-limit period.
periodKey :: Period -> Text
periodKey = \case
  CalendarMonth -> "calendar_month"
  CalendarDay -> "calendar_day"

-- | Currency a surface reward pays in.
surfaceRewardCurrency :: Currency -> SurfaceReward -> Currency
surfaceRewardCurrency billing = \case
  RewardPointsRate pid _ -> Points pid
  RewardPointsRateByAmount pid _ -> Points pid
  RewardPointsRateByMetric pid _ _ -> Points pid
  RewardFixedPoints pid _ -> Points pid
  RewardPointsPerUnit ppu -> Points (sppPoints ppu)
  _ -> billing

isPointsCurrency :: Currency -> Bool
isPointsCurrency = \case
  Points _ -> True
  _ -> False

-- Fees ------------------------------------------------------------------------

compileFee :: Ctx -> SurfaceFee -> V (CardCost, Applied)
compileFee ctx f =
  checks (predicateCurrencyErrors ctx (p /. "applies_to") (sfAppliesTo f)) $
    build <$> kind <*> waiver
  where
    p = SpecPath ["fees", unFeeId (sfId f)]
    appliesTo = maybe (GeographyIs Overseas) id (sfAppliesTo f)
    amountV = resolveMaybe ctx (p /. "amount") (sfAmount f)
    rateV = resolveMaybe ctx (p /. "rate") (sfRate f)
    rateBased = sfKind f `elem` [FeeForeignBrand, FeeIssuerForeignService]
    waiver :: V (Maybe Gate, Applied)
    waiver = case sfWaivedWhen f of
      Nothing -> pure (Nothing, [])
      Just (RequireMetricAtLeast metric amt) ->
        let path = p /. "waived_when" /. "metric_at_least" /. "amount"
         in resolve ctx path amt `andThen` \m ->
              checks
                ( currencyErrors ctx path [m]
                    <> negativeErrors path [m]
                    <> [mkError (p /. "waived_when") FeeWaiverNotApplicable | not rateBased]
                )
                (pure (Just (MetricAtLeast metric m)))
    kind :: V (CostKind, Applied)
    kind = case sfKind f of
      FeeAnnual -> amountOnly AnnualFee
      FeeFixed -> amountOnly FixedFee
      FeeForeignBrand -> rateOnly (`ForeignBrandFee` appliesTo)
      FeeIssuerForeignService -> rateOnly (`IssuerForeignServiceFee` appliesTo)
    amountOnly mk = case (sfAmount f, sfRate f) of
      (Nothing, _) -> failV p MissingFeeValue
      (Just _, Just _) -> failV p ConflictingFeeValue
      (Just _, Nothing) ->
        amountV `andThen` \case
          Nothing -> failV p MissingFeeValue
          Just m -> checks (currencyErrors ctx (p /. "amount") [m] <> negativeErrors (p /. "amount") [m]) (pure (mk m))
    rateOnly mk = case (sfAmount f, sfRate f) of
      (_, Nothing) -> failV p MissingFeeValue
      (Just _, Just _) -> failV p ConflictingFeeValue
      (Nothing, Just _) ->
        rateV `andThen` \case
          Nothing -> failV p MissingFeeValue
          Just r
            | unRate r > 1 -> failV (p /. "rate") (InvalidPercentage r)
            | otherwise -> pure (mk r)
    build (k, as) (w, ws) = (CardCost (sfId f) (sfDisplayName f) k w (sfProvenance f), as <> ws)

-- Shared checks ---------------------------------------------------------------

currencyErrors :: Ctx -> SpecPath -> [Money] -> [CompileError]
currencyErrors ctx p ms =
  [mkError p (CurrencyMismatchError (ctxCurrency ctx) (moneyCurrency m)) | m <- ms, moneyCurrency m /= ctxCurrency ctx]

negativeErrors :: SpecPath -> [Money] -> [CompileError]
negativeErrors p ms = [mkError p (NegativeLimit m) | m <- ms, isNegativeMoney m]

predicateCurrencyErrors :: Ctx -> SpecPath -> Maybe TxPredicate -> [CompileError]
predicateCurrencyErrors ctx p = maybe [] (currencyErrors ctx p . predicateMoney)

-- Verification status ---------------------------------------------------------

-- | Verified requires: no assumptions, and every material element (merchant
-- groups, metrics, pools, benefits, fees) has at least one *verified*
-- provenance entry pointing at a source with a content hash.
verificationStatus :: SurfaceCard -> Applied -> VerificationStatus
verificationStatus card applied
  | not (null applied) = AssumptionBased
  | all verifiedProv materialProvenance = Verified
  | otherwise = UnverifiedProvenance
  where
    snapshotted = Set.fromList [srcId s | s <- scSources card, isJust (srcContentHash s)]
    verifiedProv provs = any (\pv -> provStatus pv == ProvenanceVerified && Set.member (provSource pv) snapshotted) provs
    materialProvenance =
      map spoProvenance (cmPoints (scCard card))
        <> map smgProvenance (scMerchantGroups card)
        <> map smProvenance (scSpendMetrics card)
        <> map spProvenance (scBenefitPools card)
        <> map sbProvenance (scBenefits card)
        <> map sfProvenance (scFees card)
