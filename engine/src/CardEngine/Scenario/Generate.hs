-- | Scenario → ledger generation (ARCHITECTURE.md §18, §31 Phase A).
--
-- A 'Plan' fixes every declared-flexible choice of a scenario (payment
-- alternative, batch count, date shift, card). 'baselinePlan' is the user's
-- current behaviour; the optimizer proposes other legal plans. Generation is
-- pure and deterministic, and demand is conserved by construction: batches
-- of a demand always sum to its baseline amount.
module CardEngine.Scenario.Generate
  ( ScenarioError (..)
  , DemandChoice (..)
  , Plan (..)
  , validateScenario
  , baselinePlan
  , validatePlan
  , generateLedger
  , generateTransactions
  , generateAssignedLedgers
  , primaryCard
  , scenarioEnvironment
  , scenarioMonths
  , scenarioAnalysisPeriod
  , compareScenario
  , ScenarioComparisonError (..)
  , demandTotals
  , expectedDemandTotals
  , demandConserved
  ) where

import CardEngine.Compare
import CardEngine.Core.Program (CoreProgram)
import CardEngine.Eval.Environment
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Predicate (Weekday (..))
import CardEngine.Types.Time
import CardEngine.Types.Transaction
import Data.Aeson (FromJSON (..), ToJSON (..), object, withObject, (.!=), (.:), (.:?), (.=))
import Data.List (find, sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time (Day, addDays, dayOfWeek, fromGregorian, gregorianMonthLength)

data ScenarioError
  = UnsupportedScenarioVersion Int
  | EmptyHorizon
  | DuplicateDemandId Text
  | InvalidDayOfMonth Text Int
  | InvalidBatching Text
  | DuplicateAlternativeId Text Text
  | SeveralDefaultAlternatives Text
  | UnknownAlternative Text Text
  | BatchCountNotAllowed Text Int
  | DateShiftOutsideWindow Text Int
  | CardNotOwned Text CardId
  | UnknownDemand Text
  deriving stock (Eq, Show)

instance ToJSON ScenarioError where
  toJSON e = object ["code" .= code, "message" .= msg]
    where
      (code, msg) = case e of
        UnsupportedScenarioVersion v -> ("unsupported_scenario_version" :: Text, "scenario_version " <> tshow v <> " is not supported")
        EmptyHorizon -> ("empty_horizon", "horizon.months must be positive")
        DuplicateDemandId d -> ("duplicate_demand_id", d)
        InvalidDayOfMonth d n -> ("invalid_day_of_month", d <> ": " <> tshow n)
        InvalidBatching d -> ("invalid_batching", d <> ": batching counts must satisfy 1 <= min <= max and 1 <= current")
        DuplicateAlternativeId d a -> ("duplicate_alternative_id", d <> ": " <> a)
        SeveralDefaultAlternatives d -> ("several_default_alternatives", d)
        UnknownAlternative d a -> ("unknown_alternative", d <> ": " <> a)
        BatchCountNotAllowed d n -> ("batch_count_not_allowed", d <> ": " <> tshow n <> " batches are outside the declared range")
        DateShiftOutsideWindow d n -> ("date_shift_outside_window", d <> ": shift of " <> tshow n <> " days exceeds the declared window")
        CardNotOwned d c -> ("card_not_owned", d <> ": " <> unCardId c)
        UnknownDemand d -> ("unknown_demand", d)
      tshow :: Show a => a -> Text
      tshow = T.pack . show

-- | The choices made for one demand.
data DemandChoice = DemandChoice
  { dcDemand :: Text
  , dcAlternative :: Maybe Text
  , dcBatches :: Int
  , dcDayShift :: Int
  -- ^ Days added to the demand's day_of_month (0 = as planned).
  , dcCard :: Maybe CardId
  }
  deriving stock (Eq, Ord, Show)

instance ToJSON DemandChoice where
  toJSON c = object ["demand" .= dcDemand c, "alternative" .= dcAlternative c, "batches" .= dcBatches c, "day_shift" .= dcDayShift c, "card" .= dcCard c]

instance FromJSON DemandChoice where
  parseJSON = withObject "DemandChoice" $ \o ->
    DemandChoice <$> o .: "demand" <*> o .:? "alternative" <*> o .:? "batches" .!= 1 <*> o .:? "day_shift" .!= 0 <*> o .:? "card"

newtype Plan = Plan {planChoices :: [DemandChoice]}
  deriving stock (Eq, Show)

instance ToJSON Plan where
  toJSON (Plan cs) = toJSON cs

instance FromJSON Plan where
  parseJSON v = Plan <$> parseJSON v

validateScenario :: Scenario -> [ScenarioError]
validateScenario s =
  [UnsupportedScenarioVersion (snVersion s) | snVersion s /= scenarioVersionSupported]
    <> [EmptyHorizon | hzMonths (snHorizon s) <= 0]
    <> dupes (map dmId (snDemands s))
    <> concatMap demandErrors (snDemands s)
  where
    dupes ids = [DuplicateDemandId d | (d, n) <- Map.toList (Map.fromListWith (+) [(i, 1 :: Int) | i <- ids]), n > 1]
    demandErrors d =
      let b = flBatching (dmFlexibility d)
       in [InvalidDayOfMonth (dmId d) (dmDayOfMonth d) | dmDayOfMonth d < 1 || dmDayOfMonth d > 31]
            <> [InvalidBatching (dmId d) | btCurrent b < 1 || btMin b < 1 || btMin b > btMax b]
            <> [DuplicateAlternativeId (dmId d) a | (a, n) <- Map.toList (Map.fromListWith (+) [(paId x, 1 :: Int) | x <- dmAlternatives d]), n > 1]
            <> [SeveralDefaultAlternatives (dmId d) | length (filter paDefault (dmAlternatives d)) > 1]

-- | The user's current behaviour: default (or first) alternative, current
-- batch count, no date shift, the demand's fixed card (else the scenario's
-- primary card, if any).
baselinePlan :: Scenario -> Plan
baselinePlan s = Plan (map choice (snDemands s))
  where
    choice d =
      DemandChoice
        { dcDemand = dmId d
        , dcAlternative = paId <$> defaultAlternative d
        , dcBatches = btCurrent (flBatching (dmFlexibility d))
        , dcDayShift = 0
        , dcCard = case dmCard d of
            Just c -> Just c
            Nothing -> primaryCard s
        }

defaultAlternative :: Demand -> Maybe PaymentAlternative
defaultAlternative d = case dmAlternatives d of
  [] -> Nothing
  alts -> Just (fromMaybe (head' alts) (find paDefault alts))
  where
    head' (x : _) = x
    head' [] = error "unreachable"

-- | A plan is legal only if every choice stays inside the declared
-- flexibility of its demand and uses owned cards.
validatePlan :: Scenario -> Plan -> [ScenarioError]
validatePlan s (Plan choices) = concatMap check choices
  where
    demands = Map.fromList [(dmId d, d) | d <- snDemands s]
    owned = Set.fromList (snCardsOwned s)
    check c = case Map.lookup (dcDemand c) demands of
      Nothing -> [UnknownDemand (dcDemand c)]
      Just d ->
        let flex = dmFlexibility d
            b = flBatching flex
            -- the current behaviour is always legal; other counts only when batching is allowed
            legalBatches = dcBatches c == btCurrent b || (btAllowed b && dcBatches c >= btMin b && dcBatches c <= btMax b)
         in [UnknownAlternative (dmId d) a | Just a <- [dcAlternative c], a `notElem` map paId (dmAlternatives d)]
              <> [BatchCountNotAllowed (dmId d) (dcBatches c) | not legalBatches]
              <> [DateShiftOutsideWindow (dmId d) (dcDayShift c) | dcDayShift c < 0 || dcDayShift c > flDateWindowDays flex]
              <> [ CardNotOwned (dmId d) card
                 | Just card <- [dcCard c]
                 , not (Set.null owned)
                 , not (Set.member card owned)
                 ]

-- | Months generated: warm-up months followed by the horizon.
scenarioMonths :: Scenario -> [MonthKey]
scenarioMonths s =
  let start = hzStartMonth (snHorizon s)
   in monthKeysBetween (addMonths (negate (snWarmupMonths s)) start) (addMonths (hzMonths (snHorizon s) - 1) start)

scenarioAnalysisPeriod :: Scenario -> (MonthKey, MonthKey)
scenarioAnalysisPeriod s =
  let start = hzStartMonth (snHorizon s)
   in (start, addMonths (hzMonths (snHorizon s) - 1) start)

scenarioEnvironment :: Scenario -> EvalEnvironment
scenarioEnvironment s =
  EvalEnvironment
    { envAnalysisPeriod = Just (scenarioAnalysisPeriod s)
    , envFxQuotes = snFxQuotes s
    , envMetricOverrides = snPriorMetrics s
    , envFeeMode = snFeeMode s
    , envCardAnniversary = snCardAnniversary s
    }

-- | Generate the ledger for a plan. Every purchase is stamped at the
-- demand's @time_of_day@ (KST; noon by default) on its day, moved to the
-- demand's @weekday@ when one is declared; posted dates lag by
-- @posting_lag_days@. Batches split the amount evenly (remainder to the
-- first batches) and are spread evenly across the date window.
generateLedger :: Scenario -> Plan -> Either ScenarioError Ledger
generateLedger s plan = toLedger . map snd <$> generateTransactions s plan

toLedger :: [Transaction] -> Ledger
toLedger txs = Ledger 1 (map PurchasePosted (sortOn (\t -> (txOccurredAt t, txId t)) txs))

-- | The card that pays demands without an explicit assignment: the
-- scenario's first owned card, if any.
primaryCard :: Scenario -> Maybe CardId
primaryCard s = case snCardsOwned s of
  (c : _) -> Just c
  [] -> Nothing

-- | Generated transactions tagged with the id of the demand they came from.
generateTransactions :: Scenario -> Plan -> Either ScenarioError [(Text, Transaction)]
generateTransactions s plan = do
  case validateScenario s of
    (e : _) -> Left e
    [] -> Right ()
  case validatePlan s plan of
    (e : _) -> Left e
    [] -> Right ()
  let choices = Map.fromList [(dcDemand c, c) | c <- planChoices plan]
  pure (concat [map (dmId d,) (demandTxs (Map.lookup (dmId d) choices) d m) | m <- scenarioMonths s, d <- snDemands s])
  where
    demandTxs mchoice d month@(MonthKey y m)
      | not (applies (dmRecurrence d) month) = []
      | otherwise = case demandBaseline (dmAmount d) of
          Nothing -> [] -- optional demand is never spent by the engine
          Just baseAmount ->
            let choice = fromMaybe (DemandChoice (dmId d) (paId <$> defaultAlternative d) (btCurrent (flBatching (dmFlexibility d))) 0 (dmCard d)) mchoice
                alt = dcAlternative choice >>= \a -> find ((== a) . paId) (dmAlternatives d)
                amount = maybe baseAmount paAmount alt
                geography = maybe (dmGeography d) paGeography alt
                merchant = maybe (dmMerchant d) id (alt >>= paMerchant)
                channel = maybe (dmChannel d) id (alt >>= paChannel)
                n = max 1 (dcBatches choice)
                window = flDateWindowDays (dmFlexibility d)
                monthLen = gregorianMonthLength y m
                day0 = dmDayOfMonth d + dcDayShift choice
                dayFor k = onWeekday (dmWeekday d) y m (max 1 (min monthLen (day0 + (if n > 1 then (k * window) `div` (n - 1) else 0))))
                amounts = splitEven amount n
             in [ mkTx d month k (dayFor k) amt merchant channel geography
                | (k, amt) <- zip [0 ..] amounts
                ]

    applies Monthly _ = True
    applies (Once m) month = m == month

    mkTx d month k day amt merchant channel geography =
      let dayD = fromGregorian (mkYear month) (mkMonth month) day
          occurred = instantAt (dmTimeOfDay d) dayD
          posted = instantAt (dmTimeOfDay d) (addDays (fromIntegral (snPostingLagDays s)) dayD)
       in Transaction
            { txId = TransactionId (dmId d <> "-" <> renderMonthKey month <> "-" <> T.pack (show (k + 1 :: Int)))
            , txOccurredAt = occurred
            , txPostedAt = Just posted
            , txSettledAt = Nothing
            , txMerchant = Merchant merchant (dmDisplayName d)
            , txCategory = dmCategory d
            , txOriginalAmount = amt
            , txBilledAmount = amt
            , txChannel = channel
            , txGeography = geography
            , txAttributes = Set.fromList (dmAttributes d)
            }

-- | The nearest day of the month with the given weekday on or after @day@,
-- else the nearest earlier one (every month contains every weekday, so the
-- fallback never fails). 'Nothing' leaves the day unchanged.
onWeekday :: Maybe Weekday -> Integer -> Int -> Int -> Int
onWeekday Nothing _ _ day = day
onWeekday (Just (Weekday w)) y m day =
  case [c | c <- [day .. monthLen] <> reverse [1 .. day - 1], dayOfWeek (fromGregorian y m c) == w] of
    (c : _) -> c
    [] -> day
  where
    monthLen = gregorianMonthLength y m

-- | The instant at a local KST time of day on a calendar day.
instantAt :: PurchaseTime -> Day -> Instant
instantAt (PurchaseTime minutes) d =
  either (error . T.unpack) id (parseInstant (T.pack (show d) <> "T" <> pad (minutes `div` 60) <> ":" <> pad (minutes `mod` 60) <> ":00+09:00"))
  where
    pad x = T.pack ((if x < 10 then "0" else "") <> show x)

-- | Split minor units into @n@ parts differing by at most one unit; the
-- first parts carry the remainder. Sums to the original by construction.
splitEven :: Money -> Int -> [Money]
splitEven (Money cur total) n =
  let (q, r) = total `divMod` fromIntegral n
   in [Money cur (q + (if fromIntegral k < r then 1 else 0)) | k <- [0 .. n - 1]]

-- | One ledger per owned card, following the plan's card choices (a demand
-- without a choice or fixed card goes to the primary card). Every owned card
-- gets a ledger, possibly empty, so its ownership costs are still charged.
generateAssignedLedgers :: Scenario -> Plan -> Either ScenarioError (Map CardId Ledger)
generateAssignedLedgers s plan = do
  tagged <- generateTransactions s plan
  let choices = Map.fromList [(dcDemand c, c) | c <- planChoices plan]
      cardFor demandId = case Map.lookup demandId choices >>= dcCard of
        Just c -> Just c
        Nothing -> case [dmCard d | d <- snDemands s, dmId d == demandId] of
          (Just c : _) -> Just c
          _ -> primaryCard s
      grouped = Map.fromListWith (flip (<>)) [(c, [t]) | (demandId, t) <- tagged, Just c <- [cardFor demandId]]
      allOwned = Map.fromList [(c, []) | c <- snCardsOwned s]
  pure (Map.map toLedger (Map.unionWith (<>) allOwned grouped))

-- | Total generated amount per demand id (demand-conservation checks).
demandTotals :: Ledger -> Map Text Money
demandTotals l =
  Map.fromListWith add [(demandOf (txId t), txBilledAmount t) | t <- ledgerTransactions l]
  where
    add a b = Money (moneyCurrency a) (moneyMinorUnits a + moneyMinorUnits b)
    -- ids are "<demand>-<YYYY>-<MM>-<k>": three trailing segments
    demandOf (TransactionId t) = T.intercalate "-" (dropEnd 3 (T.splitOn "-" t))
    dropEnd k xs = take (length xs - k) xs

-- | What each demand's generated total must be under a plan, computed from
-- the scenario alone (occurrences × the amount of the chosen alternative or
-- the baseline amount). Optional demand is absent.
expectedDemandTotals :: Scenario -> Plan -> Map Text Money
expectedDemandTotals s (Plan choices) =
  Map.fromList
    [ (dmId d, Money (moneyCurrency amt) (moneyMinorUnits amt * fromIntegral occurrences))
    | d <- snDemands s
    , Just base <- [demandBaseline (dmAmount d)]
    , let choice = lookup (dmId d) [(dcDemand c, c) | c <- choices]
          alt = choice >>= dcAlternative >>= \a -> find ((== a) . paId) (dmAlternatives d)
          amt = maybe base paAmount alt
          occurrences = length [() | m <- scenarioMonths s, applies (dmRecurrence d) m]
    , occurrences > 0
    ]
  where
    applies Monthly _ = True
    applies (Once m) month = m == month

-- | Demand conservation (ARCHITECTURE.md §4.1): a plan fulfils exactly the
-- baseline's demand items — same demands, same occurrences — and each total
-- equals the declared amount of the chosen (explicitly supplied) alternative.
-- Batching, dates, and cards never change totals; alternatives change only
-- how an item is paid.
demandConserved :: Scenario -> Plan -> Map CardId Ledger -> Bool
demandConserved s plan ledgers =
  totals == expectedDemandTotals s plan
    && Map.keysSet totals == Map.keysSet (expectedDemandTotals s (baselinePlan s))
  where
    totals = Map.unionsWith add (map demandTotals (Map.elems ledgers))
    add a b = Money (moneyCurrency a) (moneyMinorUnits a + moneyMinorUnits b)

data ScenarioComparisonError
  = ScenarioInvalid ScenarioError
  | ScenarioComparisonFailed ComparisonError
  deriving stock (Eq, Show)

instance ToJSON ScenarioComparisonError where
  toJSON = \case
    ScenarioInvalid e -> toJSON e
    ScenarioComparisonFailed e -> toJSON e

-- | Compare cards on a scenario's baseline ledger.
compareScenario :: ComparisonMode -> [CoreProgram] -> Scenario -> Either ScenarioComparisonError ComparisonResult
compareScenario mode programs s = do
  ledger <- either (Left . ScenarioInvalid) Right (generateLedger s (baselinePlan s))
  either (Left . ScenarioComparisonFailed) Right (compareCards (ComparisonEnvironment (scenarioEnvironment s) mode) programs ledger)
