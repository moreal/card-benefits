-- | Provenance verification of the seed fixtures (ARCHITECTURE.md §25, §28,
-- G12): snapshot hashes match, every verified provenance entry quotes text
-- that occurs in its snapshot, and the programs compile as verified.
module CardEngine.ProvenanceSpec (spec) where

import CardEngine.Compile
import CardEngine.Compile.Error (CompileError (..), SpecPath (..), errorCode)
import CardEngine.Core.Program
import CardEngine.Provenance.Verify
import CardEngine.Surface.Types
import CardEngine.Types.Provenance
import Data.Aeson (Value (..), object, (.=))
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Test.Hspec
import TestUtil

-- | Fixture, assumptions it needs to compile, and the status it must reach.
seedCards :: [(FilePath, [Assumption], VerificationStatus)]
seedCards =
  [ ("cards/shinhan-happy.yaml", [], Verified)
  , ("cards/shinhan-simple-plan.yaml", [], Verified)
  , ("cards/shinhan-mrlife.yaml", [], Verified)
  ,
    ( "cards/shinhan-point-plan.yaml"
    ,
      [ Assumption (SpecPath ["benefits", "weekend-dining", "limits", "eligible_transactions", "calendar_day", "selection"]) (String "chronological") Nothing
      , Assumption (SpecPath ["benefits", "weekend-dining", "limits", "eligible_transactions", "calendar_month", "selection"]) (String "chronological") Nothing
      ]
    , AssumptionBased
    )
  , ("cards/shinhan-air-one.yaml", [Assumption (SpecPath ["card", "points", "kal-miles", "value_per_point"]) (object ["KRW" .= (15 :: Int)]) Nothing], AssumptionBased)
  , ("cards/kb-you-wish-up.yaml", [], Verified)
  , ("cards/shinhan-sol-travel.yaml", [], Verified)
  , ("cards/hyundai-zero-edition3-discount.yaml", [], Verified)
  , ("cards/hyundai-zero-edition3-point.yaml", [Assumption (SpecPath ["card", "points", "mpoint", "value_per_point"]) (object ["KRW" .= (1 :: Int)]) Nothing], AssumptionBased)
  , ("cards/kb-my-wesh.yaml", [], Verified)
  , ("cards/hyundai-zwork-edition2.yaml", [Assumption (SpecPath ["spend_metrics", "previous-month-spend", "date_basis"]) (String "occurred_date") Nothing], AssumptionBased)
  , ("cards/shinhan-cheoeum.yaml", [Assumption (SpecPath ["benefits", "telecom-10", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing], AssumptionBased)
  , ("cards/kb-kpass.yaml", [], Verified)
  ,
    ( "cards/hyundai-zfamily-edition2.yaml"
    ,
      [ Assumption (SpecPath ["benefits", "online-mall-10", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      , Assumption (SpecPath ["benefits", "hospital-pharmacy-10", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      , Assumption (SpecPath ["benefits", "academy-10", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      , Assumption (SpecPath ["benefits", "fuel-10", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      ]
    , AssumptionBased
    )
  , ("cards/hyundai-zero-up-discount.yaml", [], Verified)
  ,
    ( "cards/kb-goodday.yaml"
    ,
      [ Assumption (SpecPath ["spend_metrics", "collected-billing", "date_basis"]) (String "occurred_date") Nothing
      , Assumption (SpecPath ["benefits", "fuel-per-liter", "reward"]) (object ["percentage_off" .= (0.035 :: Double)]) (Just "기준유가 1,700원 → 3.5% (페이지 예시)")
      ]
    , AssumptionBased
    )
  ,
    ( "cards/shinhan-hipoint.yaml"
    ,
      [ Assumption (SpecPath ["benefits", "fuel-soil", "reward"]) fuelRewardAssumption (Just "기준유가 리터당 1,700원 가정")
      , Assumption (SpecPath ["benefits", "fuel-soil", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      , Assumption (SpecPath ["benefits", "fuel-hd", "reward"]) fuelRewardAssumption (Just "기준유가 리터당 1,700원 가정")
      , Assumption (SpecPath ["benefits", "fuel-hd", "limits", "eligible_transactions", "selection"]) (String "chronological") Nothing
      ]
    , AssumptionBased
    )
  ]

-- | 주유 적립: 60P per liter at an assumed 기준유가 of 1,700원.
fuelRewardAssumption :: Value
fuelRewardAssumption =
  object
    [ "points_per_unit"
        .= object
          [ "points" .= ("mysh" :: String)
          , "unit" .= object ["KRW" .= (1700 :: Int)]
          , "points_per_unit" .= (60 :: Int)
          , "accrual" .= ("per_transaction" :: String)
          ]
    ]

spec :: Spec
spec = describe "seed fixture provenance" $ mapM_ (\(rel, as, st) -> cardSpec rel as st) seedCards

cardSpec :: FilePath -> [Assumption] -> VerificationStatus -> Spec
cardSpec rel assumptions expectedStatus = describe rel $ do
  card <- runIO (loadSurfaceFixture rel)
  snapshots <- runIO $ do
    pairs <- mapM loadSnapshot [s | s <- scSources card, isJust (srcSnapshotPath s)]
    pure (Map.fromList pairs)
  it "has a snapshot with a matching content hash for every source" $ do
    length (scSources card) `shouldSatisfy` (> 0)
    mapM_ (\s -> (srcContentHash s, srcSnapshotPath s, srcFetchedAt s) `shouldSatisfy` \(h, p, f) -> isJust h && isJust p && isJust f) (scSources card)
    [i | i <- verifyCardProvenance snapshots card, isSourceIssue i] `shouldBe` []
  it "quotes every verified excerpt verbatim from its snapshot" $
    verifyCardProvenance snapshots card `shouldBe` []
  it "marks every material provenance entry verified with an excerpt" $ do
    let material = [p | (path, p) <- cardProvenance card, not (isUnmodeled path)]
    material `shouldSatisfy` (not . null)
    mapM_ (\p -> (provStatus p, provExcerpt p) `shouldSatisfy` \(st, ex) -> st == ProvenanceVerified && isJust ex) material
  it "compiles to the expected status with snapshot ids in its version" $
    case compile (CompileOptions assumptions) card of
      Left errs -> expectationFailure (show errs)
      Right p -> do
        cpStatus p `shouldBe` expectedStatus
        pvSourceSnapshotIds (cpVersion p) `shouldBe` map srcId (scSources card)
  it "refuses to compile without its assumptions when it has unresolved values" $
    case (assumptions, compile defaultCompileOptions card) of
      ([], Right _) -> pure ()
      ([], Left errs) -> expectationFailure (show errs)
      (_, Left errs) -> map (errorCode . ceKind) errs `shouldSatisfy` all (== "unresolved_source_value")
      (_, Right _) -> expectationFailure "compiled without the assumptions it needs"
  it "detects a tampered snapshot" $ do
    let tampered = Map.map (<> "tamper") snapshots
    verifyCardProvenance tampered card `shouldSatisfy` any (\i -> case piKind i of SnapshotHashMismatch _ _ -> True; _ -> False)
  it "detects an excerpt that is not in the source" $ do
    let forged = card{scBenefits = map forge (scBenefits card)}
        forge b = b{sbProvenance = [pv{provExcerpt = Just "이 문장은 출처에 없습니다"} | pv <- take 1 (sbProvenance b)]}
    verifyCardProvenance snapshots forged `shouldSatisfy` any (\i -> piKind i == ExcerptNotFound)
  where
    isSourceIssue i = case piKind i of
      SnapshotUnavailable -> True
      SnapshotHashMismatch _ _ -> True
      _ -> False
    isUnmodeled (SpecPath ("unmodeled_clauses" : _)) = True
    isUnmodeled _ = False
    loadSnapshot s = do
      let Just rel' = srcSnapshotPath s
      -- snapshot paths are repo-relative ("fixtures/sources/...")
      path <- fixturePath (drop (length ("fixtures/" :: String)) rel')
      bytes <- BS.readFile path
      pure (srcId s, bytes)
