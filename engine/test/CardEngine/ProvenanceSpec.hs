-- | Provenance verification of the seed fixtures (ARCHITECTURE.md §25, §28,
-- G12): snapshot hashes match, every verified provenance entry quotes text
-- that occurs in its snapshot, and the programs compile as verified.
module CardEngine.ProvenanceSpec (spec) where

import CardEngine.Compile
import CardEngine.Compile.Error (SpecPath (..))
import CardEngine.Core.Program
import CardEngine.Provenance.Verify
import CardEngine.Surface.Types
import CardEngine.Types.Provenance
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Test.Hspec
import TestUtil

seedCards :: [FilePath]
seedCards = ["cards/shinhan-happy.yaml", "cards/shinhan-simple-plan.yaml"]

spec :: Spec
spec = describe "seed fixture provenance" $ mapM_ cardSpec seedCards

cardSpec :: FilePath -> Spec
cardSpec rel = describe rel $ do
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
  it "compiles as a verified program with snapshot ids in its version" $
    case compile defaultCompileOptions card of
      Left errs -> expectationFailure (show errs)
      Right p -> do
        cpStatus p `shouldBe` Verified
        pvSourceSnapshotIds (cpVersion p) `shouldBe` map srcId (scSources card)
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
