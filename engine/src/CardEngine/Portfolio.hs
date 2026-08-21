-- | Two-card portfolio search over a scenario (decision 0023).
--
-- Which pair of cards, with which routing of each demand to exactly one of
-- them, maximises the combined net value? Each card is evaluated against a
-- ledger generated from *its* routed demands only (warm-up months included),
-- so splitting spend genuinely lowers each card's 전월 실적 — the effect a
-- single-card comparison cannot show.
--
-- The search is deterministic and explicitly bounded: single cards are
-- ranked first, pairs are drawn from the top-K singles, and within a pair
-- the demand routing is enumerated exhaustively when the demand count is
-- small and otherwise improved by a bounded greedy sweep from a
-- best-solo-card seed. The result reports how it searched
-- ('poExhaustive', 'prEvaluations'); a greedy result is a documented local
-- optimum, not a proof of global optimality.
module CardEngine.Portfolio
  ( PortfolioEnvironment (..)
  , defaultPortfolioEnvironment
  , PortfolioError (..)
  , PortfolioOption (..)
  , PortfolioResult (..)
  , portfolio
  ) where

import CardEngine.Compare
import CardEngine.Core.Program
import CardEngine.Scenario.Generate
import CardEngine.Scenario.Types
import CardEngine.Types.Ids
import CardEngine.Types.Money
import Data.Aeson (ToJSON (..), object, (.=))
import Data.Bits (complement, setBit, shiftL, testBit, xor, (.&.))
import Data.List (sortOn, tails)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)

data PortfolioEnvironment = PortfolioEnvironment
  { pfMode :: ComparisonMode
  , pfTopSingles :: Int
  -- ^ Pairs are drawn from the best K single cards (search-budget bound).
  , pfExhaustiveLimit :: Int
  -- ^ Up to this many demands every routing of a pair is enumerated;
  -- beyond it a bounded greedy sweep is used and reported as such.
  , pfMaxSweeps :: Int
  , pfMaxDemands :: Int
  -- ^ Explicit refusal bound (the routing space is 2^n per pair).
  }
  deriving stock (Eq, Show)

defaultPortfolioEnvironment :: PortfolioEnvironment
defaultPortfolioEnvironment =
  PortfolioEnvironment
    { pfMode = CompareExploratory
    , pfTopSingles = 5
    , pfExhaustiveLimit = 6
    , pfMaxSweeps = 3
    , pfMaxDemands = 16
    }

data PortfolioError
  = PortfolioScenarioInvalid ScenarioError
  | PortfolioComparisonFailed ComparisonError
  | PortfolioNoDemands
  | PortfolioTooManyDemands Int Int
  | PortfolioNoCards
  | PortfolioMixedCurrencies
  deriving stock (Eq, Show)

instance ToJSON PortfolioError where
  toJSON = \case
    PortfolioScenarioInvalid e -> object ["code" .= ("scenario_invalid" :: Text), "error" .= e]
    PortfolioComparisonFailed e -> object ["code" .= ("comparison_failed" :: Text), "error" .= e]
    PortfolioNoDemands -> object ["code" .= ("no_demands" :: Text), "message" .= ("the scenario has no demands to route" :: Text)]
    PortfolioTooManyDemands n limit -> object ["code" .= ("too_many_demands" :: Text), "demands" .= n, "limit" .= limit]
    PortfolioNoCards -> object ["code" .= ("no_cards" :: Text), "message" .= ("no card programs supplied" :: Text)]
    PortfolioMixedCurrencies -> object ["code" .= ("mixed_currencies" :: Text)]

-- | One portfolio (a single card, or a pair with a routing).
data PortfolioOption = PortfolioOption
  { poCards :: [(CardId, Money)]
  -- ^ Each card with the net value of its routed share (fees included).
  , poAssignment :: [(Text, CardId)]
  -- ^ demand id → card. Singles route everything to the one card.
  , poNet :: Money
  , poExhaustive :: Bool
  -- ^ Whether every routing of this pair was enumerated.
  }
  deriving stock (Eq, Show)

instance ToJSON PortfolioOption where
  toJSON o =
    object
      [ "cards" .= [object ["card_id" .= c, "net_value" .= v] | (c, v) <- poCards o]
      , "assignment" .= [object ["demand" .= d, "card_id" .= c] | (d, c) <- poAssignment o]
      , "net_value" .= poNet o
      , "exhaustive" .= poExhaustive o
      ]

data PortfolioResult = PortfolioResult
  { prBest :: PortfolioOption
  , prRunnersUp :: [PortfolioOption]
  , prSingleBest :: PortfolioOption
  , prImprovement :: Money
  -- ^ Best pair net minus best single net; negative means one card wins.
  , prPairsEvaluated :: Int
  , prEvaluations :: Int
  -- ^ Distinct (card, demand subset) ledgers generated and evaluated.
  }
  deriving stock (Eq, Show)

instance ToJSON PortfolioResult where
  toJSON r =
    object
      [ "best" .= prBest r
      , "runners_up" .= prRunnersUp r
      , "single_best" .= prSingleBest r
      , "improvement" .= prImprovement r
      , "pairs_evaluated" .= prPairsEvaluated r
      , "evaluations" .= prEvaluations r
      ]

-- ---------------------------------------------------------------------------

type Memo = Map (CardId, Int) Integer

portfolio :: PortfolioEnvironment -> [CoreProgram] -> Scenario -> Either PortfolioError PortfolioResult
portfolio env programs s = do
  case validateScenario s of
    (e : _) -> Left (PortfolioScenarioInvalid e)
    [] -> Right ()
  case programs of
    [] -> Left PortfolioNoCards
    (p0 : rest)
      | any ((/= cpBillingCurrency p0) . cpBillingCurrency) rest -> Left PortfolioMixedCurrencies
      | otherwise -> Right ()
  let demands = snDemands s
      n = length demands
      cur = case programs of
        (p0 : _) -> cpBillingCurrency p0
        [] -> KRW
      full = (1 `shiftL` n) - 1 :: Int
  case () of
    _
      | n == 0 -> Left PortfolioNoDemands
      | n > pfMaxDemands env -> Left (PortfolioTooManyDemands n (pfMaxDemands env))
      | otherwise -> Right ()
  -- 1. singles, full basket each
  (singleNets, memo1) <- netsFor s env demands [(p, full) | p <- programs] Map.empty
  let rankedSingles = sortOn (\(p, v) -> (negate v, unCardId (cpCardId p))) (zip programs singleNets)
      (bestSingleP, bestSingleNet) = case rankedSingles of
        (x : _) -> x
        [] -> error "unreachable: programs is non-empty"
      singleOption =
        PortfolioOption
          { poCards = [(cpCardId bestSingleP, Money cur bestSingleNet)]
          , poAssignment = [(dmId d, cpCardId bestSingleP) | d <- demands]
          , poNet = Money cur bestSingleNet
          , poExhaustive = True
          }
      candidates = take (max 2 (pfTopSingles env)) (map fst rankedSingles)
      pairs = [(a, b) | (a : bs) <- tails candidates, b <- bs]
  -- 2. best routing per pair
  (options, memo2) <-
    foldEither
      (\(acc, m) pr -> (\(opt, m') -> (opt : acc, m')) <$> bestRouting env s cur demands full pr m)
      ([], memo1)
      pairs
  let ranked = sortOn (\o -> (negate (moneyMinorUnits (poNet o)), map (unCardId . fst) (poCards o))) options
  case ranked of
    [] ->
      -- fewer than two cards: the portfolio degenerates to the single best
      Right
        PortfolioResult
          { prBest = singleOption
          , prRunnersUp = []
          , prSingleBest = singleOption
          , prImprovement = Money cur 0
          , prPairsEvaluated = 0
          , prEvaluations = Map.size memo2
          }
    (best : rest) ->
      Right
        PortfolioResult
          { prBest = best
          , prRunnersUp = take 2 rest
          , prSingleBest = singleOption
          , prImprovement = Money cur (moneyMinorUnits (poNet best) - bestSingleNet)
          , prPairsEvaluated = length pairs
          , prEvaluations = Map.size memo2
          }

-- | Best routing of the demands between the two cards of a pair.
bestRouting
  :: PortfolioEnvironment
  -> Scenario
  -> Currency
  -> [Demand]
  -> Int
  -> (CoreProgram, CoreProgram)
  -> Memo
  -> Either PortfolioError (PortfolioOption, Memo)
bestRouting env s cur demands full (a, b) memo0 = do
  let exhaustive = n <= pfExhaustiveLimit env
  (mask0, memo1) <-
    if exhaustive
      then pickBest [0 .. full] memo0
      else do
        -- seed: each demand to whichever card earns more on it alone
        (seedMask, m1) <-
          foldEither
            ( \(mask, m) (i, _) -> do
                (va, m') <- netOf s env demands a (1 `shiftL` i) m
                (vb, m'') <- netOf s env demands b (1 `shiftL` i) m'
                pure (if va >= vb then setBit mask i else mask, m'')
            )
            (0 :: Int, memo0)
            (zip [0 ..] demands)
        (swept, m2) <- sweep seedMask m1 (pfMaxSweeps env)
        -- the greedy walk can start in a bad basin (e.g. a seed that splits
        -- a metric both cards then miss); the trivial routings — everything
        -- on one card — are always candidates too
        pickBest [swept, full, 0] m2
  (va, memo2) <- netOf s env demands a mask0 memo1
  (vb, memo3) <- netOf s env demands b (complementMask mask0) memo2
  let assignment = [(dmId d, cpCardId (if testBit mask0 i then a else b)) | (i, d) <- zip [0 ..] demands]
  pure
    ( PortfolioOption
        { poCards = [(cpCardId a, Money cur va), (cpCardId b, Money cur vb)]
        , poAssignment = assignment
        , poNet = Money cur (va + vb)
        , poExhaustive = exhaustive
        }
    , memo3
    )
  where
    n = length demands
    complementMask m = complement m .&. full
    total mask m = do
      (va, m1) <- netOf s env demands a mask m
      (vb, m2) <- netOf s env demands b (complementMask mask) m1
      pure (va + vb, m2)
    pickBest masks m0 = do
      (v0, mm) <- total 0 m0
      (\(mask, _, m') -> (mask, m'))
        <$> foldEither
          ( \(bestMask, bestVal, m) mask -> do
              (v, m') <- total mask m
              pure (if v > bestVal then (mask, v, m') else (bestMask, bestVal, m'))
          )
          (0 :: Int, v0, mm)
          masks
    sweep mask m 0 = pure (mask, m)
    sweep mask m k = do
      ((mask', m'), changed) <-
        foldEither
          ( \((cm, im), ch) i -> do
              (v0, im1) <- total cm im
              (v1, im2) <- total (cm `xor` (1 `shiftL` i)) im1
              pure (if v1 > v0 then ((cm `xor` (1 `shiftL` i), im2), True) else ((cm, im2), ch))
          )
          ((mask, m), False)
          [0 .. n - 1]
      if changed then sweep mask' m' (k - 1) else pure (mask', m')

-- | Memoised net value of one card over the ledger generated from the
-- masked subset of demands (fees always charged, even on an empty subset).
netOf :: Scenario -> PortfolioEnvironment -> [Demand] -> CoreProgram -> Int -> Memo -> Either PortfolioError (Integer, Memo)
netOf s env demands program mask memo =
  case Map.lookup key memo of
    Just v -> Right (v, memo)
    Nothing -> do
      let subset = [d | (i, d) <- zip [0 ..] demands, testBit mask i]
          s' = s{snDemands = subset}
      ledger <- either (Left . PortfolioScenarioInvalid) Right (generateLedger s' (baselinePlan s'))
      cr <- either (Left . PortfolioComparisonFailed) Right (compareCards (ComparisonEnvironment (scenarioEnvironment s') (pfMode env)) [program] ledger)
      v <- case crCards cr of
        [c] -> Right (moneyMinorUnits (cmpNetValue c))
        _ -> Left (PortfolioComparisonFailed NoCardsToCompare)
      Right (v, Map.insert key v memo)
  where
    key = (cpCardId program, mask)

-- | Batch 'netOf' over several (card, mask) requests.
netsFor :: Scenario -> PortfolioEnvironment -> [Demand] -> [(CoreProgram, Int)] -> Memo -> Either PortfolioError ([Integer], Memo)
netsFor s env demands reqs memo0 =
  (\(vs, m) -> (reverse vs, m))
    <$> foldEither
      (\(acc, m) (p, mask) -> (\(v, m') -> (v : acc, m')) <$> netOf s env demands p mask m)
      ([], memo0)
      reqs

-- | Left-fold in Either, threading state.
foldEither :: (st -> x -> Either e st) -> st -> [x] -> Either e st
foldEither f = foldl' (\acc x -> acc >>= \st -> f st x) . Right
