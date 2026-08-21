-- | Deterministic evaluator (ARCHITECTURE.md §20–§22).
--
-- Evaluation is an event/state transition system: the normalised ledger is
-- stepped in canonical order; period state (pool remaining, per-rule counts
-- and totals, metrics) is opened and closed per calendar month; every
-- transaction/rule pair leaves a trace.
module CardEngine.Eval.Evaluate
  ( evaluate
  , evaluateVerified
  ) where

import CardEngine.Core.Expr
import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Metrics (computeMetrics)
import CardEngine.Eval.Normalize
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Surface.Types (Accrual (..), BenefitStacking (..), ReversalHandling (..), SelectionPolicy (..))
import CardEngine.Types.Ids
import CardEngine.Types.Ledger (Ledger, Reversal (..))
import CardEngine.Types.Money
import CardEngine.Types.Predicate (PredicateEnv (..), evalPredicate)
import CardEngine.Types.Provenance (VerificationStatus (..))
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import CardEngine.Version (engineVersion, surfaceDslVersion)
import Crypto.Hash.SHA256 qualified as SHA256
import Data.Aeson (encode)
import Data.ByteString.Base16 qualified as B16
import Data.Foldable (foldlM)
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import Data.Text (Text)
import Data.Text.Encoding (decodeUtf8)
import Data.Time (Day, fromGregorian, toGregorian)

-- ---------------------------------------------------------------------------
-- Public API

-- | Exploratory evaluation: accepts any compiled program (including
-- assumption-based and unverified-provenance ones). Assumptions are echoed
-- in the trace and meta.
evaluate :: EvalEnvironment -> CoreProgram -> Ledger -> Either EvalError Evaluation
evaluate env p ledger = do
  nl <- normalizeLedger env p ledger
  -- decision 0021: a settlement grant has no defined clawback moment, so a
  -- ledger that needs clawbacks refuses a program with deferred rules.
  case ([r | r <- cpRules p, isDeferred p r], [revId r | EvClawback _ r <- nlEvents nl]) of
    (dr : _, rv : _) -> Left (UnsupportedClawbackWithDeferredSettlement (brId dr) rv)
    _ -> Right ()
  range@(start, end) <- analysisRange env p nl
  let ctx = Ctx env p nl
      st0 =
        EvalState
          { esCurrent = Nothing
          , esClosed = []
          , esGrants = Map.empty
          , esTrace = []
          , esForeignFees = 0
          }
      st1 = st0{esTrace = reverse (map AssumptionApplied (cpAssumptions p) <> nlFxTrace nl <> [TransactionRemovedByReversal (txId t) (revId r) m RestoreOriginalPeriod | (t, r, m) <- nlRemoved nl])}
  (_, st2) <- ensurePeriod ctx start st1
  st3 <- foldlM (step ctx range) st2 (nlEvents nl)
  st4 <- closeThrough ctx end st3
  let periods = reverse (esClosed st4)
      cur = cpBillingCurrency p
      total f = Money cur (sum [moneyMinorUnits (f s) | s <- periods])
      gross = total psGrossRewards
      discounts = total psDiscounts
      cashback = total psCashback
      pointsEarned = Map.unionsWith (+) (map psPoints periods)
      pointsValue = Money cur (sum [n * pointValue p pid | (pid, n) <- Map.toList pointsEarned])
      (cardFees, feeTrace) = cardFeeCharges env range p
      foreignFees = Money cur (esForeignFees st4)
      net = Money cur (moneyMinorUnits gross - moneyMinorUnits cardFees - moneyMinorUnits foreignFees)
  pure
    Evaluation
      { evGrossRewards = gross
      , evDiscounts = discounts
      , evCashback = cashback
      , evPointsEarned = pointsEarned
      , evPointsValue = pointsValue
      , evCardFees = cardFees
      , evForeignFees = foreignFees
      , evNetCardValue = net
      , evPeriods = periods
      , evTrace = reverse (esTrace st4) <> feeTrace
      , evMeta =
          EvalMeta
            { emEngineVersion = engineVersion
            , emSurfaceDslVersion = surfaceDslVersion
            , emCoreSemanticsVersion = pvCoreSemanticsVersion (cpVersion p)
            , emCardProgramVersion = pvSpecHash (cpVersion p)
            , emCardId = cpCardId p
            , emVerificationStatus = cpStatus p
            , emSourceSnapshotIds = pvSourceSnapshotIds (cpVersion p)
            , emAssumptions = cpAssumptions p
            , emAnalysisPeriod = range
            , emLedgerHash = ledgerHash ledger
            , emFxSnapshotIds = mapMaybe fxSnapshotId (envFxQuotes env)
            }
      }

-- | Value of one point of a programme in the billing currency (minor units).
-- The compiler guarantees every referenced programme is declared.
pointValue :: CoreProgram -> PointsId -> Integer
pointValue p pid = maybe 0 (moneyMinorUnits . pdValuePerPoint) (Map.lookup pid (cpPoints p))

-- | Verified evaluation refuses programs that are not 'Verified'.
evaluateVerified :: EvalEnvironment -> CoreProgram -> Ledger -> Either EvalError Evaluation
evaluateVerified env p ledger
  | cpStatus p == Verified = evaluate env p ledger
  | otherwise = Left (ProgramNotVerified (cpStatus p))

-- | Rules settled at period close instead of in real time (decision 0021):
-- any count limit with a ranked selection policy, or a pool allocated
-- by_rule_priority.
isDeferred :: CoreProgram -> BenefitRule -> Bool
isDeferred p r =
  any ((/= Chronological) . clSelection) (brCountLimits r)
    || case (`Map.lookup` cpPools p) =<< brPool r of
      Just pool | ByRulePriority _ <- bpAllocation pool -> True
      _ -> False

-- | Deferred rules in settlement order: declaration order, except that the
-- consumers of a by_rule_priority pool form one block in the pool's
-- priority order, at the earliest consumer's declaration position.
settlementOrder :: CoreProgram -> [BenefitRule]
settlementOrder p = go [] (cpRules p)
  where
    go _ [] = []
    go seen (r : rest)
      | brId r `elem` seen || not (isDeferred p r) = go seen rest
      | otherwise = case bpAllocation <$> ((`Map.lookup` cpPools p) =<< brPool r) of
          Just (ByRulePriority rids) ->
            let block = [rule | rid <- rids, Just rule <- [lookupRule rid p], isDeferred p rule, rid `notElem` seen]
             in block <> go (seen <> map brId block) rest
          _ -> r : go (brId r : seen) rest

-- | Hash of the canonical ledger (input order does not matter).
ledgerHash :: Ledger -> Text
ledgerHash = decodeUtf8 . B16.encode . SHA256.hashlazy . encode . canonicalLedger

-- ---------------------------------------------------------------------------
-- State

data Ctx = Ctx
  { ctxEnv :: EvalEnvironment
  , ctxProgram :: CoreProgram
  , ctxLedger :: NormalizedLedger
  }

data PeriodState = PeriodState
  { psMonth :: MonthKey
  , psMetrics :: Map MetricId MetricTrace
  , psPoolCapacity :: Map PoolId Integer
  , psPoolRemaining :: Map PoolId Integer
  , psRuleCount :: Map RuleId Int
  , psRuleDayCount :: Map (RuleId, Day) Int
  -- ^ Daily counts, keyed by rule and local day.
  , psRuleTotal :: Map RuleId Integer
  , psRuleDayTotal :: Map (RuleId, Day) Integer
  -- ^ Granted reward per rule and local day, for calendar_day period caps
  -- (decision 0022).
  , psRuleBase :: Map RuleId Integer
  -- ^ Running eligible base amount per rule (period-total point accrual and
  -- calendar_month spend caps, decision 0024). Under a spend cap the
  -- crossing transaction adds only its eligible (clamped) part.
  , psRuleDayBase :: Map (RuleId, Day) Integer
  -- ^ Running eligible base per rule and local day (calendar_day spend caps).
  , psCandidates :: Map RuleId [(Transaction, Day)]
  -- ^ Matched, gate-passing transactions of deferred rules, in chronological
  -- order, awaiting month-end settlement (decision 0021).
  , psPointsEarned :: Map PointsId Integer
  , psGross :: Integer
  , psDiscount :: Integer
  , psCashbackTotal :: Integer
  }

data EvalState = EvalState
  { esCurrent :: Maybe PeriodState
  , esClosed :: [PeriodSummary]
  , esGrants :: Map TransactionId [(RuleId, RewardKind, Integer)]
  -- ^ Rewards granted per transaction (for clawbacks).
  , esTrace :: [TraceEvent]
  , esForeignFees :: Integer
  }

emit :: TraceEvent -> EvalState -> EvalState
emit e st = st{esTrace = e : esTrace st}

-- ---------------------------------------------------------------------------
-- Analysis range

analysisRange :: EvalEnvironment -> CoreProgram -> NormalizedLedger -> Either EvalError (MonthKey, MonthKey)
analysisRange env p nl = case envAnalysisPeriod env of
  Just (a, b)
    | a <= b -> Right (a, b)
    | otherwise -> Left EmptyAnalysisPeriod
  Nothing -> do
    months <- mapM (transactionMonth p) [t | EvPurchase t <- nlEvents nl]
    case months of
      [] -> Left EmptyAnalysisPeriod
      _ -> Right (minimum months, maximum months)

-- ---------------------------------------------------------------------------
-- Periods

openPeriod :: Ctx -> MonthKey -> Either EvalError PeriodState
openPeriod ctx month = do
  metrics <- computeMetrics p (ctxEnv ctx) (ctxLedger ctx) month
  let exprEnv = ExprEnv Nothing (Map.map mtValue metrics)
  capacities <- traverse (\pool -> either (Left . CapacityFailure (bpId pool)) (Right . moneyMinorUnits) (evalExpr exprEnv (capacityExpr (cpBillingCurrency p) (bpCapacity pool)))) (cpPools p)
  pure
    PeriodState
      { psMonth = month
      , psMetrics = metrics
      , psPoolCapacity = capacities
      , psPoolRemaining = capacities
      , psRuleCount = Map.empty
      , psRuleDayCount = Map.empty
      , psRuleTotal = Map.empty
      , psRuleDayTotal = Map.empty
      , psRuleBase = Map.empty
      , psRuleDayBase = Map.empty
      , psCandidates = Map.empty
      , psPointsEarned = Map.empty
      , psGross = 0
      , psDiscount = 0
      , psCashbackTotal = 0
      }
  where
    p = ctxProgram ctx

closePeriod :: Ctx -> PeriodState -> EvalState -> EvalState
closePeriod ctx ps0 st0 =
  emit (PeriodClosed (psMonth ps) (m (psGross ps)) [(pid, pm pid (cap - rem'), pm pid cap) | (pid, cap) <- Map.toList (psPoolCapacity ps), let rem' = psPoolRemaining ps Map.! pid]) $
    st{esCurrent = Nothing, esClosed = summary : esClosed st}
  where
    (ps, st) = settleDeferred ctx ps0 st0
    cur = cpBillingCurrency (ctxProgram ctx)
    m = Money cur
    pm pid = Money (poolCurrencyOf (ctxProgram ctx) pid)
    ruleCurrency rid = maybe cur (rewardCurrency cur . brReward) (lookupRule rid (ctxProgram ctx))
    summary =
      PeriodSummary
        { psPeriod = psMonth ps
        , psGrossRewards = m (psGross ps)
        , psDiscounts = m (psDiscount ps)
        , psCashback = m (psCashbackTotal ps)
        , psPoints = psPointsEarned ps
        , psRuleTotals = Map.mapWithKey (\rid n -> Money (ruleCurrency rid) n) (psRuleTotal ps)
        , psPools = [PoolUsage pid (pm pid (cap - psPoolRemaining ps Map.! pid)) (pm pid cap) | (pid, cap) <- Map.toList (psPoolCapacity ps)]
        }

-- | Make @month@ the current period, closing/opening intermediate months.
-- Returns the (possibly new) current period state alongside the state.
ensurePeriod :: Ctx -> MonthKey -> EvalState -> Either EvalError (PeriodState, EvalState)
ensurePeriod ctx month st = case esCurrent st of
  Just ps
    | psMonth ps >= month -> Right (ps, st) -- events are ordered, so > cannot happen
    | otherwise -> ensurePeriod ctx month (closePeriod ctx ps st)
  Nothing -> do
    let target = case esClosed st of
          (last' : _) -> addMonths 1 (psPeriod last')
          [] -> month
        firstMonth = if target < month then target else month
    ps <- openPeriod ctx firstMonth
    let st' = emit (periodOpenedTrace' ctx ps) st{esCurrent = Just ps}
    if firstMonth == month then Right (ps, st') else ensurePeriod ctx month st'

periodOpenedTrace' :: Ctx -> PeriodState -> TraceEvent
periodOpenedTrace' ctx ps =
  PeriodOpened
    (psMonth ps)
    (Map.elems (psMetrics ps))
    [PoolCapacityTrace pid (Money (poolCurrencyOf (ctxProgram ctx) pid) cap) | (pid, cap) <- Map.toList (psPoolCapacity ps)]

poolCurrencyOf :: CoreProgram -> PoolId -> Currency
poolCurrencyOf p pid = maybe (cpBillingCurrency p) poolCurrency (Map.lookup pid (cpPools p))

-- | Close every period up to and including @end@.
closeThrough :: Ctx -> MonthKey -> EvalState -> Either EvalError EvalState
closeThrough ctx end st = do
  (ps, st') <- ensurePeriod ctx end st
  Right (closePeriod ctx ps st')

-- ---------------------------------------------------------------------------
-- Stepping

step :: Ctx -> (MonthKey, MonthKey) -> EvalState -> EvalEvent -> Either EvalError EvalState
step ctx (start, end) st = \case
  EvPurchase t -> do
    month <- transactionMonth p t
    if month < start || month > end
      then Right (emit (TransactionSkipped (txId t) OutsideAnalysisPeriod) st)
      else do
        (ps, st1) <- ensurePeriod ctx month st
        (ps', traces, grants) <- applyRules ctx t ps
        let st2 = foldl (flip emit) st1 (map RuleEvaluated traces)
            st3 = st2{esCurrent = Just ps', esGrants = if null grants then esGrants st2 else Map.insert (txId t) grants (esGrants st2)}
        Right (chargeTransactionFees ctx t st3)
  EvClawback t r -> do
    let month = monthKeyOf (cpTimezone p) (reversalInstant p r)
    if month < start || month > end
      then Right (emit (TransactionSkipped (txId t) OutsideAnalysisPeriod) st)
      else do
        (ps, st1) <- ensurePeriod ctx month st
        case Map.lookup (txId t) (esGrants st1) of
          Nothing -> Right (emit (ClawbackWithoutRecordedReward (txId t) (revId r) month) st1)
          Just grants ->
            let apply (psAcc, stAcc) (rule, kind, amt) =
                  ( psAcc
                      { psGross = psGross psAcc - valued kind amt
                      , psDiscount = psDiscount psAcc - (if kind == Discount then amt else 0)
                      , psCashbackTotal = psCashbackTotal psAcc - (if kind == Cashback then amt else 0)
                      , psPointsEarned = case kind of
                          PointsKind pid -> Map.insertWith (+) pid (negate amt) (psPointsEarned psAcc)
                          _ -> psPointsEarned psAcc
                      , psRuleTotal = Map.insertWith (+) rule (negate amt) (psRuleTotal psAcc)
                      }
                  , emit (Clawback (txId t) (revId r) month rule (Money (kindCurrency kind) (negate amt))) stAcc
                  )
                (ps', st2) = foldl apply (ps, st1) grants
             in Right st2{esCurrent = Just ps', esGrants = Map.delete (txId t) (esGrants st2)}
  where
    p = ctxProgram ctx
    cur = cpBillingCurrency p
    kindCurrency = \case
      PointsKind pid -> Points pid
      _ -> cur
    valued kind amt = case kind of
      PointsKind pid -> amt * pointValue p pid
      _ -> amt

-- | Evaluate every rule against one purchase, in declaration order.
-- Real-time rules grant immediately; deferred rules (decision 0021) only
-- record candidates here — their outcome is traced at month-end settlement.
applyRules :: Ctx -> Transaction -> PeriodState -> Either EvalError (PeriodState, [RuleTrace], [(RuleId, RewardKind, Integer)])
applyRules ctx t ps0 = go ps0 [] [] [] (cpRules p)
  where
    p = ctxProgram ctx
    cur = cpBillingCurrency p
    month = psMonth ps0
    txDay = transactionDay p t
    go ps _ traces grants [] = Right (ps, reverse traces, reverse grants)
    go ps rewardedBy traces grants (rule : rest) = do
      matches <- either (Left . PredicateFailure (txId t)) Right (evalPredicate (PredicateEnv (cpMerchantGroups p) (cpTimezone p)) (brPredicate rule) t)
      let trace o = RuleTrace (txId t) (brId rule) month o
          -- rewardedBy holds this transaction's rewarding rules in
          -- declaration order; under exclusive_first_rewarded any earlier
          -- reward blocks, under stackable only a declared exclusivity does
          blockedBy = case cpStacking p of
            ExclusiveFirstRewarded -> take 1 rewardedBy
            Stackable -> take 1 [r | r <- rewardedBy, r `elem` brExclusiveWith rule]
      if not matches
        then go ps rewardedBy (trace NotMatched : traces) grants rest
        else case gateOutcome ps rule of
          Just o -> go ps rewardedBy (trace o : traces) grants rest
          Nothing
            | isDeferred p rule ->
                go ps{psCandidates = Map.insertWith (\new old -> old <> new) (brId rule) [(t, txDay)] (psCandidates ps)} rewardedBy traces grants rest
            | otherwise -> case blockedBy of
                (by : _) -> go ps rewardedBy (trace (ExcludedByStacking by) : traces) grants rest
                [] ->
                  let (outcome, ps') = attemptReward p t txDay ps rule
                   in case outcome of
                        Rewarded d ->
                          go ps' (rewardedBy <> [brId rule]) (trace outcome : traces) ((brId rule, rdKind d, moneyMinorUnits (rdFinalReward d)) : grants) rest
                        _ -> go ps rewardedBy (trace outcome : traces) grants rest

    gateOutcome ps rule = case brGate rule of
      Nothing -> Nothing
      Just (MetricAtLeast mid threshold) ->
        let value = maybe (zeroMoney cur) mtValue (Map.lookup mid (psMetrics ps))
         in if moneyMinorUnits value < moneyMinorUnits threshold then Just (GateNotMet mid value threshold) else Nothing

-- | The transaction's local day under the card's date basis (period
-- bucketing, daily count buckets).
transactionDay :: CoreProgram -> Transaction -> Day
transactionDay p t = maybe (localDayOf (cpTimezone p) (txOccurredAt t)) (localDayOf (cpTimezone p)) (dateFor (cpDateBasis p) t)

-- | Raw reward of one transaction before any cap. @baseBefore@ is the
-- rule's running eligible base (period_total accrual reads it). @effBase@
-- is the amount actually rewarded: the billed amount, clamped to a spend
-- cap's remaining eligible amount (decision 0024). Rate tiers keyed on the
-- transaction amount still select by the FULL billed amount; by-metric
-- tiers select by the period's metric value.
rawRewardOf :: Map MetricId Money -> BenefitRule -> Integer -> Transaction -> Integer -> Integer
rawRewardOf metrics rule baseBefore t effBase = case brReward rule of
  PercentageOff r -> onEff r
  PercentageOffByAmount tiers -> onEff (rateForAmount tiers (txBilledAmount t))
  PercentageOffByMetric mid tiers -> onEff (metricRate mid tiers)
  FixedDiscount m -> moneyMinorUnits m
  FixedCashback m -> moneyMinorUnits m
  PointsRate _ r -> onEff r
  PointsRateByAmount _ tiers -> onEff (rateForAmount tiers (txBilledAmount t))
  PointsRateByMetric _ mid tiers -> onEff (metricRate mid tiers)
  FixedPoints _ n -> n
  PointsPerUnitReward ppu -> case ppuAccrual ppu of
    PerTransaction -> unitPoints ppu effBase
    -- accrue on the period's running total: what the total earns now minus what it earned before
    PeriodTotal -> unitPoints ppu (baseBefore + effBase) - unitPoints ppu baseBefore
  where
    effMoney = Money (moneyCurrency (txBilledAmount t)) effBase
    onEff r = moneyMinorUnits (applyRate (brRounding rule) r effMoney)
    metricRate mid tiers = maybe (Rate 0) (rateForAmount tiers) (Map.lookup mid metrics)
    unitPoints ppu amount = roundRational (ppuRounding ppu) (fromInteger amount / fromInteger (moneyMinorUnits (ppuUnit ppu))) * ppuPointsPerUnit ppu

-- | Reward after the per-transaction cap, used to rank candidates under
-- highest_reward. period_total accrual and spend caps are refused at
-- compile time for that policy, so ranking with a zero running base and
-- the full billed amount is exact.
rankingReward :: Map MetricId Money -> BenefitRule -> Transaction -> Integer
rankingReward metrics rule t =
  let base = moneyMinorUnits (txBilledAmount t)
      raw0 = rawRewardOf metrics rule 0 t base
      raw = case rewardKind (brReward rule) of
        PointsKind _ -> max 0 raw0
        _ -> max 0 (min raw0 base)
   in maybe raw (min raw . moneyMinorUnits) (brPerTransactionCap rule)

-- | Count-limit check then the reward pipeline for one (transaction, rule)
-- pair. Shared by real-time evaluation and month-end settlement (decision
-- 0021). On a non-'Rewarded' outcome the input state is returned unchanged.
attemptReward :: CoreProgram -> Transaction -> Day -> PeriodState -> BenefitRule -> (RuleOutcome, PeriodState)
attemptReward p t txDay ps rule =
  case [st | (cl, st) <- zip (brCountLimits rule) selections, usedFor cl >= maxFor cl] of
    (st : _) -> (CountExhausted st, ps)
    [] -> reward
  where
    cur = cpBillingCurrency p
    usedFor cl = case clPeriod cl of
      CalendarMonth -> Map.findWithDefault 0 (brId rule) (psRuleCount ps)
      CalendarDay -> Map.findWithDefault 0 (brId rule, txDay) (psRuleDayCount ps)
    maxFor cl = countForMetrics (Map.map mtValue (psMetrics ps)) (clMaxCount cl)
    selections = [SelectionTrace (clSelection cl) (usedFor cl + 1) (maxFor cl) (clPeriod cl) | cl <- brCountLimits rule]

    reward =
      let base = moneyMinorUnits (txBilledAmount t)
          rc = rewardCurrency cur (brReward rule)
          kind = rewardKind (brReward rule)
          baseBefore = Map.findWithDefault 0 (brId rule) (psRuleBase ps)
          -- spend caps (decisions 0024/0026): the rule only rewards the
          -- remaining eligible transaction amount; with several caps the
          -- binding (smallest-remaining) one clamps
          spendUsed sc = case scPeriod sc of
            CalendarMonth -> baseBefore
            CalendarDay -> Map.findWithDefault 0 (brId rule, txDay) (psRuleDayBase ps)
          capRemaining sc = max 0 (spendMaxFor (Map.map mtValue (psMetrics ps)) (scMax sc) - spendUsed sc)
          spendRemaining = case brSpendCaps rule of
            [] -> Nothing
            caps -> Just (minimum (map capRemaining caps))
          spendExhausted = maybe False (<= 0) spendRemaining
          effBase = maybe base (min base) spendRemaining
          raw0 = rawRewardOf (Map.map mtValue (psMetrics ps)) rule baseBefore t effBase
          -- a money reward never exceeds the billed amount (documented engine rule); points may
          raw = case kind of
            PointsKind _ -> max 0 raw0
            _ -> max 0 (min raw0 base)
          afterTx = maybe raw (min raw . moneyMinorUnits) (brPerTransactionCap rule)
          -- the cap's own period decides which running total bounds it:
          -- calendar_month the rule's month total, calendar_day the rule's
          -- total for the transaction's local day (decision 0022)
          capUsed pc = case pcPeriod pc of
            CalendarMonth -> Map.findWithDefault 0 (brId rule) (psRuleTotal ps)
            CalendarDay -> Map.findWithDefault 0 (brId rule, txDay) (psRuleDayTotal ps)
          periodRemaining = fmap (\pc -> max 0 (moneyMinorUnits (pcMax pc) - capUsed pc)) (brPeriodCap rule)
          afterPeriod = maybe afterTx (min afterTx) periodRemaining
          poolRemaining = fmap (\pid -> Map.findWithDefault 0 pid (psPoolRemaining ps)) (brPool rule)
          final = maybe afterPeriod (min afterPeriod) poolRemaining
          selection = case [st | st <- selections, stPeriod st == CalendarMonth] of
            (st : _) -> Just st
            [] -> case selections of
              (st : _) -> Just st
              [] -> Nothing
          detail =
            RewardDetail
              { rdKind = kind
              , rdReward = brReward rule
              , rdBaseAmount = txBilledAmount t
              , rdRawReward = Money rc raw
              , rdPerTransactionCap = brPerTransactionCap rule
              , rdAfterTransactionCap = Money rc afterTx
              , rdPeriodCapRemainingBefore = Money rc <$> periodRemaining
              , rdAfterPeriodCap = Money rc afterPeriod
              , rdPool = brPool rule
              , rdPoolRemainingBefore = Money rc <$> poolRemaining
              , rdPoolConsumed = fmap (const (Money rc final)) (brPool rule)
              , rdSpendCapRemainingBefore = Money cur <$> spendRemaining
              , rdEligibleBase = fmap (const (Money cur effBase)) spendRemaining
              , rdFinalReward = Money rc final
              , rdSelection = selection
              , rdSelections = selections
              }
          valuedFinal = case kind of
            PointsKind pid -> final * pointValue p pid
            _ -> final
          psWithBase = ps{psRuleBase = Map.insertWith (+) (brId rule) effBase (psRuleBase ps), psRuleDayBase = Map.insertWith (+) (brId rule, txDay) effBase (psRuleDayBase ps)}
       in if final > 0
            then
              ( Rewarded detail
              , psWithBase
                  { psPoolRemaining = maybe (psPoolRemaining ps) (\pid -> Map.adjust (subtract final) pid (psPoolRemaining ps)) (brPool rule)
                  , psRuleCount = Map.insertWith (+) (brId rule) 1 (psRuleCount ps)
                  , psRuleDayCount = Map.insertWith (+) (brId rule, txDay) 1 (psRuleDayCount ps)
                  , psRuleTotal = Map.insertWith (+) (brId rule) final (psRuleTotal ps)
                  , psRuleDayTotal = Map.insertWith (+) (brId rule, txDay) final (psRuleDayTotal ps)
                  , psPointsEarned = case kind of
                      PointsKind pid -> Map.insertWith (+) pid final (psPointsEarned ps)
                      _ -> psPointsEarned ps
                  , psGross = psGross ps + valuedFinal
                  , psDiscount = psDiscount ps + (if kind == Discount then final else 0)
                  , psCashbackTotal = psCashbackTotal ps + (if kind == Cashback then final else 0)
                  }
              )
            else
              let reason
                    | spendExhausted = SpendCapExhausted
                    | raw == 0 = RawRewardZero
                    | afterPeriod == 0 && afterTx > 0 = PeriodCapExhausted
                    | otherwise = PoolExhausted
               in (ZeroReward reason detail, ps)

-- | Month-end settlement (decision 0021): walk each deferred rule's
-- candidates in ranked order against the period's remaining capacity.
-- Real-time grants always win stacking conflicts; deferred rules block each
-- other in settlement order.
settleDeferred :: Ctx -> PeriodState -> EvalState -> (PeriodState, EvalState)
settleDeferred ctx ps0 st0 = foldl settleRule (ps0, st0) (settlementOrder p)
  where
    p = ctxProgram ctx
    settleRule (ps, st) rule = foldl (settleCandidate rule) (ps, st) (ranked rule ps)
    ranked rule ps =
      let cands = Map.findWithDefault [] (brId rule) (psCandidates ps)
       in case [clSelection cl | cl <- brCountLimits rule, clSelection cl /= Chronological] of
            (HighestTransactionAmount : _) -> sortOn (negate . moneyMinorUnits . txBilledAmount . fst) cands
            (HighestReward : _) -> sortOn (negate . rankingReward (Map.map mtValue (psMetrics ps)) rule . fst) cands
            _ -> cands
    settleCandidate rule (ps, st) (t, day) =
      let txGrants = [rid | (rid, _, _) <- Map.findWithDefault [] (txId t) (esGrants st)]
          blockedBy = case cpStacking p of
            ExclusiveFirstRewarded -> take 1 txGrants
            Stackable -> take 1 [r | r <- txGrants, r `elem` brExclusiveWith rule]
          traceO o = RuleEvaluated (RuleTrace (txId t) (brId rule) (psMonth ps) o)
       in case blockedBy of
            (by : _) -> (ps, emit (traceO (ExcludedByStacking by)) st)
            [] ->
              let (outcome, ps') = attemptReward p t day ps rule
                  st' = emit (traceO outcome) st
               in case outcome of
                    Rewarded d -> (ps', st'{esGrants = Map.insertWith (\new old -> old <> new) (txId t) [(brId rule, rdKind d, moneyMinorUnits (rdFinalReward d))] (esGrants st')})
                    _ -> (ps, st')

-- ---------------------------------------------------------------------------
-- Fees

-- | Rate-based (foreign) fees attributable to a single transaction.
chargeTransactionFees :: Ctx -> Transaction -> EvalState -> EvalState
chargeTransactionFees ctx t st0 = foldl charge st0 (cpFees p)
  where
    p = ctxProgram ctx
    cur = cpBillingCurrency p
    charge st cost = case ccKind cost of
      ForeignBrandFee rate pr -> rateFee st cost "foreign_brand_fee" rate pr
      IssuerForeignServiceFee rate pr -> rateFee st cost "issuer_foreign_service_fee" rate pr
      _ -> st
    rateFee st cost kind rate pr =
      case evalPredicate (PredicateEnv (cpMerchantGroups p) (cpTimezone p)) pr t of
        Right True ->
          let fee = moneyMinorUnits (applyRate RoundDown rate (txBilledAmount t))
           in if fee > 0
                then case waiver st cost of
                  Just (mid, value, threshold) ->
                    emit (TransactionFeeWaived (txId t) (ccId cost) kind (Money cur fee) mid value threshold) st
                  Nothing ->
                    emit (TransactionFeeCharged (txId t) (ccId cost) kind (Money cur fee)) st{esForeignFees = esForeignFees st + fee}
                else st
        _ -> st
    -- the fee's gate, evaluated against the open period's metrics; a gate
    -- that is not met (or an absent period, which cannot happen for a
    -- purchase) charges the fee
    waiver st cost = do
      MetricAtLeast mid threshold <- ccWaivedWhen cost
      ps <- esCurrent st
      let value = maybe (zeroMoney cur) mtValue (Map.lookup mid (psMetrics ps))
      if moneyMinorUnits value >= moneyMinorUnits threshold
        then Just (mid, value, threshold)
        else Nothing

-- | Ownership costs over the analysis horizon (ARCHITECTURE.md §16).
cardFeeCharges :: EvalEnvironment -> (MonthKey, MonthKey) -> CoreProgram -> (Money, [TraceEvent])
cardFeeCharges env (start, end) p = (Money cur total, traces)
  where
    cur = cpBillingCurrency p
    months = length (monthKeysBetween start end)
    startedYears = (months + 11) `div` 12
    charges = mapMaybe chargeOf (cpFees p)
    total = sum [moneyMinorUnits amt * fromIntegral n | (_, _, amt, n) <- charges]
    traces = [FeeCharged fid kind (Money cur (moneyMinorUnits amt * fromIntegral n)) n | (fid, kind, amt, n) <- charges]
    chargeOf cost = case ccKind cost of
      AnnualFee amt -> Just (ccId cost, "annual_fee", amt, annualOccurrences)
      FixedFee amt -> Just (ccId cost, "fixed_fee", amt, if envFeeMode env == AcquisitionMode then 1 else 0)
      _ -> Nothing
    annualOccurrences = case envFeeMode env of
      AcquisitionMode -> startedYears
      ExistingPortfolioMode -> maybe 0 renewalsInHorizon (envCardAnniversary env)
    -- number of anniversaries (same month/day each year) falling inside the horizon
    renewalsInHorizon :: Day -> Int
    renewalsInHorizon anniversary =
      let (_, am, ad) = toGregorian anniversary
          years = [mkYear start - 1 .. mkYear end + 1]
          inRange d = let k = monthKeyOfDay d in k >= start && k <= end
       in length [() | y <- years, let d = fromGregorian y am ad, inRange d, d > anniversary || y > mkYear (monthKeyOfDay anniversary)]
