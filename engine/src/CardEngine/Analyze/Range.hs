-- | Break-even range analysis (ARCHITECTURE.md §32–§34).
--
-- MVP analyser: extract candidate breakpoints from the card programs, add
-- the user's bounds, partition the parameter space, evaluate representative
-- points, refine cells whose result changes internally, and emit intervals
-- (1D) or cells (2D) with the winner and the sampled advantage range. When
-- the varied demand's transaction shape is flexible, the analysis can report
-- best/worst cases across the allowed batch counts instead of one number.
module CardEngine.Analyze.Range
  ( RangeParameter (..)
  , ShapeMode (..)
  , RangeOptions (..)
  , defaultRangeOptions
  , RangeError (..)
  , Sample (..)
  , Interval (..)
  , RangeResult (..)
  , mergeIntervals
  , analyzeRange1D
  , Cell (..)
  , Range2DResult (..)
  , analyzeRange2D
  ) where

import CardEngine.Analyze.Breakpoints
import CardEngine.Compare
import CardEngine.Core.Program
import CardEngine.Eval.Environment (FxQuote (..), convertWithQuote)
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Money
import Data.Aeson (FromJSON (..), ToJSON (..), Value (..), object, withObject, (.!=), (.:), (.:?), (.=))
import Data.Aeson.Types (typeMismatch)
import Data.List (nub, sort, sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import Data.Text (Text)
import Data.Text qualified as T

-- | Vary one demand's monthly amount between two bounds.
data RangeParameter = RangeParameter
  { rpDemand :: Text
  , rpFrom :: Money
  , rpTo :: Money
  }
  deriving stock (Eq, Show)

instance FromJSON RangeParameter where
  parseJSON = withObject "RangeParameter" $ \o -> RangeParameter <$> o .: "demand" <*> o .: "from" <*> o .: "to"

instance ToJSON RangeParameter where
  toJSON r = object ["demand" .= rpDemand r, "from" .= rpFrom r, "to" .= rpTo r]

-- | How the varied demand's transaction shape is treated.
data ShapeMode
  = -- | Use the demand's current batch count only.
    CurrentShape
  | -- | Evaluate every allowed batch count and report best/worst cases.
    BestWorstShape
  deriving stock (Eq, Show)

instance FromJSON ShapeMode where
  parseJSON = \case
    String "current" -> pure CurrentShape
    String "best_worst" -> pure BestWorstShape
    v -> typeMismatch "shape (current | best_worst)" v

instance ToJSON ShapeMode where
  toJSON = \case
    CurrentShape -> "current"
    BestWorstShape -> "best_worst"

data RangeOptions = RangeOptions
  { roResolution :: Money
  , roMaxEvaluations :: Int
  , roShape :: ShapeMode
  , roMode :: ComparisonMode
  }
  deriving stock (Eq, Show)

defaultRangeOptions :: RangeOptions
defaultRangeOptions = RangeOptions{roResolution = krw 10000, roMaxEvaluations = 4000, roShape = CurrentShape, roMode = CompareVerifiedOnly}

instance FromJSON RangeOptions where
  parseJSON = withObject "RangeOptions" $ \o ->
    RangeOptions
      <$> o .:? "resolution" .!= krw 10000
      <*> o .:? "max_evaluations" .!= 4000
      <*> o .:? "shape" .!= CurrentShape
      <*> o .:? "mode" .!= CompareVerifiedOnly

data RangeError
  = RangeUnknownDemand Text
  | RangeDemandNotVariable Text
  | RangeInvalidBounds Money Money
  | RangeCurrencyMismatch Currency Currency
  | RangeTooManyEvaluations Int Int
  | RangeScenarioError ScenarioError
  | RangeComparisonError ComparisonError
  deriving stock (Eq, Show)

instance ToJSON RangeError where
  toJSON = \case
    RangeUnknownDemand d -> object ["code" .= ("unknown_demand" :: Text), "demand" .= d]
    RangeDemandNotVariable d -> object ["code" .= ("demand_not_variable" :: Text), "demand" .= d, "message" .= ("only required_exact / required_range demands can be varied" :: Text)]
    RangeInvalidBounds a b -> object ["code" .= ("invalid_bounds" :: Text), "from" .= a, "to" .= b]
    RangeCurrencyMismatch a b -> object ["code" .= ("currency_mismatch" :: Text), "expected" .= a, "actual" .= b]
    RangeTooManyEvaluations n limit -> object ["code" .= ("too_many_evaluations" :: Text), "needed" .= n, "limit" .= limit]
    RangeScenarioError e -> toJSON e
    RangeComparisonError e -> toJSON e

-- | One evaluated point: parameter value(s) → net value per card. In
-- best/worst mode the per-card values are the min and max across shapes.
data Sample = Sample
  { smX :: Money
  , smY :: Maybe Money
  , smNet :: Map CardId (Money, Money)
  , smWinner :: Maybe CardId
  }
  deriving stock (Eq, Show)

instance ToJSON Sample where
  toJSON s =
    object
      [ "x" .= smX s
      , "y" .= smY s
      , "net" .= Map.fromList [(unCardId c, object ["min" .= lo, "max" .= hi]) | (c, (lo, hi)) <- Map.toList (smNet s)]
      , "winner" .= smWinner s
      ]

data Interval = Interval
  { ivFrom :: Money
  , ivTo :: Money
  , ivWinner :: Maybe CardId
  -- ^ 'Nothing' when the sampled points disagree or tie ("depends").
  , ivMinAdvantage :: Money
  , ivMaxAdvantage :: Money
  , ivSamples :: [Sample]
  , ivNote :: Text
  }
  deriving stock (Eq, Show)

instance ToJSON Interval where
  toJSON i =
    object
      [ "from" .= ivFrom i
      , "to" .= ivTo i
      , "winner" .= ivWinner i
      , "min_advantage" .= ivMinAdvantage i
      , "max_advantage" .= ivMaxAdvantage i
      , "samples" .= ivSamples i
      , "note" .= ivNote i
      ]

data RangeResult = RangeResult
  { rrParameter :: RangeParameter
  , rrIntervals :: [Interval]
  , rrBreakpoints :: [Money]
  , rrOtherMonthlySpend :: Money
  -- ^ Sum of the other demands' monthly baseline amounts in the billing
  -- currency, so the UI can label x as "total monthly spend" (x + offset).
  , rrShapeAssumption :: Text
  , rrEvaluations :: Int
  , rrCards :: [CardId]
  }
  deriving stock (Eq, Show)

instance ToJSON RangeResult where
  toJSON r =
    object
      [ "parameter" .= rrParameter r
      , "intervals" .= rrIntervals r
      , "breakpoints" .= rrBreakpoints r
      , "other_monthly_spend" .= rrOtherMonthlySpend r
      , "shape_assumption" .= rrShapeAssumption r
      , "evaluations" .= rrEvaluations r
      , "cards" .= rrCards r
      ]

-- ---------------------------------------------------------------------------
-- Shared machinery

data Ctx = Ctx
  { cxScenario :: Scenario
  , cxPrograms :: [CoreProgram]
  , cxOptions :: RangeOptions
  , cxCurrency :: Currency
  }

setDemandAmount :: Text -> Money -> Scenario -> Scenario
setDemandAmount did amt s = s{snDemands = [if dmId d == did then d{dmAmount = RequiredExact amt} else d | d <- snDemands s]}

setDemandBatches :: Text -> Int -> Scenario -> Scenario
setDemandBatches did n s = s{snDemands = [if dmId d == did then d{dmFlexibility = (dmFlexibility d){flBatching = (flBatching (dmFlexibility d)){btCurrent = n}}} else d | d <- snDemands s]}

lookupDemand :: Text -> Scenario -> Either RangeError Demand
lookupDemand did s = case [d | d <- snDemands s, dmId d == did] of
  (d : _) -> Right d
  [] -> Left (RangeUnknownDemand did)

checkParameter :: Currency -> Scenario -> RangeParameter -> Either RangeError Demand
checkParameter cur s p = do
  d <- lookupDemand (rpDemand p) s
  case dmAmount d of
    OptionalUpTo _ -> Left (RangeDemandNotVariable (rpDemand p))
    _ -> Right ()
  if moneyCurrency (rpFrom p) /= cur then Left (RangeCurrencyMismatch cur (moneyCurrency (rpFrom p))) else Right ()
  if moneyCurrency (rpTo p) /= cur then Left (RangeCurrencyMismatch cur (moneyCurrency (rpTo p))) else Right ()
  if moneyMinorUnits (rpFrom p) > moneyMinorUnits (rpTo p) || moneyMinorUnits (rpFrom p) < 0 then Left (RangeInvalidBounds (rpFrom p) (rpTo p)) else Right ()
  pure d

-- | Batch counts to consider for a demand under the shape mode.
shapesFor :: ShapeMode -> Demand -> [Int]
shapesFor mode d =
  let b = flBatching (dmFlexibility d)
   in case mode of
        CurrentShape -> [btCurrent b]
        BestWorstShape -> if btAllowed b then nub (btCurrent b : [btMin b .. btMax b]) else [btCurrent b]

-- | Evaluate the scenario with the given demand amounts, over all shapes of
-- the varied demands; returns per-card (min, max) net values.
evalPoint :: Ctx -> [(Text, Money)] -> Either RangeError (Map CardId (Money, Money))
evalPoint ctx assignments = do
  let s0 = foldr (\(d, m) acc -> setDemandAmount d m acc) (cxScenario ctx) assignments
  demands <- mapM (\(d, _) -> lookupDemand d s0) assignments
  let shapeSets = map (shapesFor (roShape (cxOptions ctx))) demands
      combos = sequence shapeSets
  results <- mapM (\shape -> evalOnce (foldr (\(d, n) acc -> setDemandBatches (dmId d) n acc) s0 (zip demands shape))) combos
  pure (Map.unionsWith merge results)
  where
    merge (lo1, hi1) (lo2, hi2) = (minM lo1 lo2, maxM hi1 hi2)
    minM a b = if moneyMinorUnits a <= moneyMinorUnits b then a else b
    maxM a b = if moneyMinorUnits a >= moneyMinorUnits b then a else b
    evalOnce s = do
      r <- either (Left . scenarioErr) Right (compareScenario (roMode (cxOptions ctx)) (cxPrograms ctx) s)
      pure (Map.fromList [(cmpCardId c, (cmpNetValue c, cmpNetValue c)) | c <- crCards r])
    scenarioErr = \case
      ScenarioInvalid e -> RangeScenarioError e
      ScenarioComparisonFailed e -> RangeComparisonError e

-- | Winner at a sample: the card whose *worst* case beats every other card's
-- *best* case ("guaranteed better"); 'Nothing' otherwise.
winnerOf :: Map CardId (Money, Money) -> Maybe CardId
winnerOf nets = case sortOn (negate . moneyMinorUnits . fst . snd) (Map.toList nets) of
  ((c, (lo, _)) : rest)
    | all (\(_, (_, hi)) -> moneyMinorUnits lo > moneyMinorUnits hi) rest -> Just c
    | null rest -> Just c
  _ -> Nothing

advantageAt :: Map CardId (Money, Money) -> Maybe CardId -> Money
advantageAt nets w = case w of
  Nothing -> zero
  Just c ->
    let (lo, _) = nets Map.! c
        others = [hi | (o, (_, hi)) <- Map.toList nets, o /= c]
     in case others of
          [] -> zero
          _ -> Money (moneyCurrency lo) (moneyMinorUnits lo - maximum (map moneyMinorUnits others))
  where
    zero = case Map.elems nets of
      ((m, _) : _) -> zeroMoney (moneyCurrency m)
      [] -> krw 0

sampleAt :: Ctx -> Text -> Money -> Either RangeError Sample
sampleAt ctx did x = do
  nets <- evalPoint ctx [(did, x)]
  pure (Sample x Nothing nets (winnerOf nets))

-- | Candidate x breakpoints for the varied demand: transaction-space
-- thresholds scaled by the demand's batch count(s), period thresholds, and
-- metric thresholds shifted by the metric's value when the demand is zero.
candidateBreakpoints :: Ctx -> Demand -> Either RangeError [Money]
candidateBreakpoints ctx d = do
  bases <- mapM metricBase (cxPrograms ctx)
  let cur = cxCurrency ctx
      shapes = shapesFor (roShape (cxOptions ctx)) d
      txPoints = [Money cur (moneyMinorUnits b * fromIntegral n) | p <- cxPrograms ctx, b <- bkTransaction (programBreakpoints p), n <- shapes]
      periodPoints = [b | p <- cxPrograms ctx, b <- bkPeriod (programBreakpoints p)]
      metricPoints =
        [ Money cur (moneyMinorUnits t - moneyMinorUnits base)
        | (p, baseMap) <- zip (cxPrograms ctx) bases
        , (mid, t) <- bkMetric (programBreakpoints p)
        , Just base <- [Map.lookup mid baseMap]
        ]
  pure (sortOn moneyMinorUnits (nub (filter ((>= 0) . moneyMinorUnits) (txPoints <> periodPoints <> metricPoints))))
  where
    -- metric values in the first analysed month when the varied demand is zero
    metricBase p = do
      let s0 = setDemandAmount (dmId d) (zeroMoney (cxCurrency ctx)) (cxScenario ctx)
      r <- either (Left . scenarioErr) Right (compareScenario (roMode (cxOptions ctx)) [p] s0)
      let firstMonth = fst (crAnalysisPeriod r)
      pure $
        Map.fromList
          [ (mtMetric mt, mtValue mt)
          | c <- crCards r
          , PeriodOpened m mts _ <- evTrace (cmpEvaluation c)
          , m == firstMonth
          , mt <- mts
          ]
    scenarioErr = \case
      ScenarioInvalid e -> RangeScenarioError e
      ScenarioComparisonFailed e -> RangeComparisonError e

-- ---------------------------------------------------------------------------
-- 1D

analyzeRange1D :: RangeOptions -> [CoreProgram] -> Scenario -> RangeParameter -> Either RangeError RangeResult
analyzeRange1D opts programs scenario param = do
  let cur = case programs of
        (p : _) -> cpBillingCurrency p
        [] -> KRW
      ctx = Ctx scenario programs opts cur
  d <- checkParameter cur scenario param
  breakpoints <- candidateBreakpoints ctx d
  let lo = moneyMinorUnits (rpFrom param)
      hi = moneyMinorUnits (rpTo param)
      inner = [b | b <- map moneyMinorUnits breakpoints, b > lo, b < hi]
      edges = nub (sort ([lo] <> inner <> [hi]))
      seeds = zip edges (drop 1 edges)
      -- worst case: every seed interval refines down to the resolution
      resolution = max 1 (moneyMinorUnits (roResolution opts))
      worstCase = sum [3 * max 1 (ceilLog2 ((b - a) `div` resolution + 1)) | (a, b) <- seeds] + 3
  if worstCase > roMaxEvaluations opts then Left (RangeTooManyEvaluations worstCase (roMaxEvaluations opts)) else Right ()
  (intervals, count) <-
    if lo == hi
      then do
        -- degenerate range: a single point
        smp <- sampleAt ctx (rpDemand param) (Money cur lo)
        let w = smWinner smp
            adv = advantageAt (smNet smp) w
        pure ([Interval (Money cur lo) (Money cur hi) w adv adv [smp] "single point"], 1)
      else refineAll ctx (rpDemand param) resolution seeds
  let others = otherMonthlySpend cur scenario (rpDemand param)
  pure
    RangeResult
      { rrParameter = param
      , rrIntervals = mergeIntervals intervals
      , rrBreakpoints = map (Money cur) inner
      , rrOtherMonthlySpend = others
      , rrShapeAssumption = shapeNote opts d
      , rrEvaluations = count
      , rrCards = map cpCardId programs
      }
  where
    ceilLog2 :: Integer -> Int
    ceilLog2 n = length (takeWhile (< n) (iterate (* 2) 1))

shapeNote :: RangeOptions -> Demand -> Text
shapeNote opts d =
  let b = flBatching (dmFlexibility d)
   in case roShape opts of
        CurrentShape -> "assumes " <> dmId d <> " is paid in " <> tshow (btCurrent b) <> " transaction(s) per month"
        BestWorstShape
          | btAllowed b -> "best/worst case over " <> tshow (btMin b) <> "–" <> tshow (btMax b) <> " transactions per month for " <> dmId d
          | otherwise -> "assumes " <> dmId d <> " is paid in " <> tshow (btCurrent b) <> " transaction(s) per month (no batching flexibility declared)"
  where
    tshow :: Show a => a -> Text
    tshow = T.pack . show

-- | Monthly baseline amount of every other demand, in the billing currency
-- (foreign-currency demands converted with the scenario's quote when one is
-- supplied; otherwise omitted).
otherMonthlySpend :: Currency -> Scenario -> Text -> Money
otherMonthlySpend cur s did =
  Money cur (sum (mapMaybe monthly [d | d <- snDemands s, dmId d /= did, dmRecurrence d == Monthly]))
  where
    monthly d = do
      base <- demandBaseline (dmAmount d)
      let alt = case dmAlternatives d of
            [] -> Nothing
            alts ->
              Just
                ( case filter paDefault alts of
                    (a : _) -> a
                    [] -> headA alts
                )
          amt = maybe base paAmount alt
      toBilling amt
    headA (x : _) = x
    headA [] = error "unreachable"
    toBilling m
      | moneyCurrency m == cur = Just (moneyMinorUnits m)
      | otherwise = case [q | q <- snFxQuotes s, fxBase q == moneyCurrency m, fxQuote q == cur] of
          (q : _) -> Just (moneyMinorUnits (convertWithQuote q m))
          [] -> Nothing

-- | Merge adjacent intervals with the same winner (advantage range widened,
-- samples concatenated) so the result reads as regions: "between X and Y,
-- card A is better". Breakpoints are still reported separately.
mergeIntervals :: [Interval] -> [Interval]
mergeIntervals = foldr step []
  where
    step i (j : rest)
      | ivWinner i == ivWinner j && ivTo i == ivFrom j =
          j
            { ivFrom = ivFrom i
            , ivMinAdvantage = minM (ivMinAdvantage i) (ivMinAdvantage j)
            , ivMaxAdvantage = maxM (ivMaxAdvantage i) (ivMaxAdvantage j)
            , ivSamples = ivSamples i <> ivSamples j
            , ivNote = if ivNote i == ivNote j then ivNote i else ivNote i <> "; " <> ivNote j
            }
            : rest
    step i acc = i : acc
    minM a b = if moneyMinorUnits a <= moneyMinorUnits b then a else b
    maxM a b = if moneyMinorUnits a >= moneyMinorUnits b then a else b

-- | Refine seed intervals until the winner is stable across the interval's
-- sample points or the interval is at the resolution.
refineAll :: Ctx -> Text -> Integer -> [(Integer, Integer)] -> Either RangeError ([Interval], Int)
refineAll ctx did resolution seeds = go seeds [] 0
  where
    cur = cxCurrency ctx
    go [] acc n = Right (reverse acc, n)
    go ((a, b) : rest) acc n = do
      sa <- sampleAt ctx did (Money cur a)
      sm <- sampleAt ctx did (Money cur ((a + b) `div` 2))
      sb <- sampleAt ctx did (Money cur (max a (b - 1)))
      let samples = [sa, sm, sb]
          winners = map smWinner samples
          stable = all (== smWinner sa) winners
          width = b - a
      if stable || width <= resolution
        then go rest (mkInterval a b samples : acc) (n + 3)
        else do
          let mid = (a + b) `div` 2
          go ((a, mid) : (mid, b) : rest) acc (n + 3)
    mkInterval a b samples =
      let w = smWinner (headS samples)
          consistent = all ((== w) . smWinner) samples
          winner = if consistent then w else Nothing
          advantages = [advantageAt (smNet s) winner | s <- samples]
          note
            | not consistent = "winner changes inside this interval (below resolution)"
            | winner == Nothing = "no card is better across all sampled points and shapes"
            | otherwise = "advantage range is over the sampled points"
       in Interval
            { ivFrom = Money cur a
            , ivTo = Money cur b
            , ivWinner = winner
            , ivMinAdvantage = Money cur (minimum (map moneyMinorUnits advantages))
            , ivMaxAdvantage = Money cur (maximum (map moneyMinorUnits advantages))
            , ivSamples = samples
            , ivNote = note
            }
    headS (x : _) = x
    headS [] = error "unreachable: three samples"

-- ---------------------------------------------------------------------------
-- 2D

data Cell = Cell
  { clX :: (Money, Money)
  , clY :: (Money, Money)
  , clWinner :: Maybe CardId
  , clMinAdvantage :: Money
  , clMaxAdvantage :: Money
  , clSamples :: [Sample]
  }
  deriving stock (Eq, Show)

instance ToJSON Cell where
  toJSON c =
    object
      [ "x" .= [fst (clX c), snd (clX c)]
      , "y" .= [fst (clY c), snd (clY c)]
      , "winner" .= clWinner c
      , "min_advantage" .= clMinAdvantage c
      , "max_advantage" .= clMaxAdvantage c
      , "samples" .= clSamples c
      ]

data Range2DResult = Range2DResult
  { r2X :: RangeParameter
  , r2Y :: RangeParameter
  , r2Cells :: [Cell]
  , r2XBreakpoints :: [Money]
  , r2YBreakpoints :: [Money]
  , r2ShapeAssumption :: Text
  , r2Evaluations :: Int
  , r2Cards :: [CardId]
  }
  deriving stock (Eq, Show)

instance ToJSON Range2DResult where
  toJSON r =
    object
      [ "x" .= r2X r
      , "y" .= r2Y r
      , "cells" .= r2Cells r
      , "x_breakpoints" .= r2XBreakpoints r
      , "y_breakpoints" .= r2YBreakpoints r
      , "shape_assumption" .= r2ShapeAssumption r
      , "evaluations" .= r2Evaluations r
      , "cards" .= r2Cards r
      ]

analyzeRange2D :: RangeOptions -> [CoreProgram] -> Scenario -> RangeParameter -> RangeParameter -> Either RangeError Range2DResult
analyzeRange2D opts programs scenario px py = do
  let cur = case programs of
        (p : _) -> cpBillingCurrency p
        [] -> KRW
      ctx = Ctx scenario programs opts cur
  dx <- checkParameter cur scenario px
  dy <- checkParameter cur scenario py
  bx <- candidateBreakpoints ctx dx
  by <- candidateBreakpoints ctx dy
  let edgesOf p bs =
        let lo = moneyMinorUnits (rpFrom p)
            hi = moneyMinorUnits (rpTo p)
         in nub (sort ([lo] <> [b | b <- map moneyMinorUnits bs, b > lo, b < hi] <> [hi]))
      xs = edgesOf px bx
      ys = edgesOf py by
      cells0 = [((a, b), (c, d)) | (a, b) <- zip xs (drop 1 xs), (c, d) <- zip ys (drop 1 ys)]
      resolution = max 1 (moneyMinorUnits (roResolution opts))
      worstCase = 5 * length cells0 * 4
  if worstCase > roMaxEvaluations opts then Left (RangeTooManyEvaluations worstCase (roMaxEvaluations opts)) else Right ()
  (cells, count) <- refineCells ctx (rpDemand px) (rpDemand py) resolution (roMaxEvaluations opts) cells0
  pure
    Range2DResult
      { r2X = px
      , r2Y = py
      , r2Cells = cells
      , r2XBreakpoints = map (Money cur) (drop 1 (init' xs))
      , r2YBreakpoints = map (Money cur) (drop 1 (init' ys))
      , r2ShapeAssumption = shapeNote opts dx <> "; " <> shapeNote opts dy
      , r2Evaluations = count
      , r2Cards = map cpCardId programs
      }
  where
    init' xs = take (length xs - 1) xs

refineCells :: Ctx -> Text -> Text -> Integer -> Int -> [((Integer, Integer), (Integer, Integer))] -> Either RangeError ([Cell], Int)
refineCells ctx dx dy resolution limit = go [] 0
  where
    cur = cxCurrency ctx
    go acc n [] = Right (reverse acc, n)
    go acc n (((a, b), (c, d)) : rest)
      | n > limit = Left (RangeTooManyEvaluations n limit)
      | otherwise = do
          let pts = [(a, c), (max a (b - 1), c), (a, max c (d - 1)), (max a (b - 1), max c (d - 1)), ((a + b) `div` 2, (c + d) `div` 2)]
          samples <- mapM (\(x, y) -> sample2 x y) pts
          let w = smWinner (headS samples)
              stable = all ((== w) . smWinner) samples
              small = (b - a) <= resolution && (d - c) <= resolution
          if stable || small
            then go (mkCell (a, b) (c, d) samples : acc) (n + 5) rest
            else
              let mx = (a + b) `div` 2
                  my = (c + d) `div` 2
                  quads =
                    [ ((a, mx), (c, my))
                    , ((mx, b), (c, my))
                    , ((a, mx), (my, d))
                    , ((mx, b), (my, d))
                    ]
                  -- only split along axes that still have room
                  splits
                    | (b - a) <= resolution = [((a, b), (c, my)), ((a, b), (my, d))]
                    | (d - c) <= resolution = [((a, mx), (c, d)), ((mx, b), (c, d))]
                    | otherwise = quads
               in go acc (n + 5) (splits <> rest)
    sample2 x y = do
      nets <- evalPoint ctx [(dx, Money cur x), (dy, Money cur y)]
      pure (Sample (Money cur x) (Just (Money cur y)) nets (winnerOf nets))
    mkCell (a, b) (c, d) samples =
      let w = smWinner (headS samples)
          consistent = all ((== w) . smWinner) samples
          winner = if consistent then w else Nothing
          advantages = [advantageAt (smNet s) winner | s <- samples]
       in Cell
            { clX = (Money cur a, Money cur b)
            , clY = (Money cur c, Money cur d)
            , clWinner = winner
            , clMinAdvantage = Money cur (minimum (map moneyMinorUnits advantages))
            , clMaxAdvantage = Money cur (maximum (map moneyMinorUnits advantages))
            , clSamples = samples
            }
    headS (x : _) = x
    headS [] = error "unreachable: samples non-empty"
