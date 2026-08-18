-- | Card catalog: Surface DSL files loaded from a directory at startup and
-- compiled once. The API never fetches or mutates cards at request time.
module CardApi.Catalog
  ( Catalog (..)
  , CatalogEntry (..)
  , loadCatalog
  , emptyCatalog
  , lookupCard
  , cardVersions
  , entryVersionHash
  , ScenarioCatalog (..)
  , loadScenarioCatalog
  , emptyScenarioCatalog
  , lookupScenario
  ) where

import CardEngine.Compile (CompileOptions (..), compile, specHash)
import CardEngine.Compile.Error (CompileError)
import CardEngine.Core.Program (CoreProgram (..), ProgramVersion (..))
import CardEngine.Provenance.Verify (ProvenanceIssue, verifyCardProvenance)
import CardEngine.Scenario.Types (Scenario (..))
import CardEngine.Surface.Parse (parseSurfaceYaml)
import CardEngine.Surface.Types (CardMeta (..), SurfaceCard (..))
import CardEngine.Types.Ids (CardId (..))
import CardEngine.Types.Provenance (SourceRef (..))
import Data.ByteString qualified as BS
import Data.List (isSuffixOf, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Yaml qualified as Yaml
import System.Directory (doesDirectoryExist, doesFileExist, listDirectory)
import System.FilePath (takeBaseName, takeDirectory, (</>))

data CatalogEntry = CatalogEntry
  { catPath :: FilePath
  , ceSurface :: SurfaceCard
  , ceProgram :: Either [CompileError] CoreProgram
  -- ^ Compiled without assumptions; 'Left' when the spec has unresolved
  -- values or errors (still listed, as a draft).
  , ceProvenanceIssues :: [ProvenanceIssue]
  -- ^ Snapshot hash / excerpt problems found at load time. A non-empty list
  -- means the card's rules may be based on an outdated or missing snapshot
  -- (ARCHITECTURE.md §47) and the UI must say so.
  }

data Catalog = Catalog
  { catalogEntries :: Map CardId CatalogEntry
  -- ^ Current version of each card (files directly under the cards directory).
  , catalogVersions :: Map CardId [CatalogEntry]
  -- ^ Every known version of each card: the current one plus files under
  -- @archive/@ (older specs kept for reproducibility, ARCHITECTURE.md §25).
  }

emptyCatalog :: Catalog
emptyCatalog = Catalog Map.empty Map.empty

lookupCard :: CardId -> Catalog -> Maybe CatalogEntry
lookupCard cid = Map.lookup cid . catalogEntries

-- | All versions of a card, current first.
cardVersions :: CardId -> Catalog -> [CatalogEntry]
cardVersions cid c = Map.findWithDefault [] cid (catalogVersions c)

-- | Spec hash of an entry (the card program version), when it compiles;
-- otherwise the hash of the surface spec itself so drafts are addressable too.
entryVersionHash :: CatalogEntry -> Text
entryVersionHash e = case ceProgram e of
  Right p -> pvSpecHash (cpVersion p)
  Left _ -> specHash (ceSurface e)

-- | Load every @*.yaml@ card in the directory (non-recursive) as the current
-- versions, plus @archive/*.yaml@ as historical versions. Files that do not
-- parse are reported and skipped; files that parse but do not compile are
-- kept as drafts.
loadCatalog :: FilePath -> IO (Catalog, [(FilePath, CompileError)])
loadCatalog dir = do
  exists <- doesDirectoryExist dir
  if not exists
    then pure (emptyCatalog, [])
    else do
      files <- sort . filter (".yaml" `isSuffixOf`) <$> listDirectory dir
      results <- mapM (load . (dir </>)) files
      archiveExists <- doesDirectoryExist (dir </> "archive")
      archived <-
        if archiveExists
          then do
            afiles <- sort . filter (".yaml" `isSuffixOf`) <$> listDirectory (dir </> "archive")
            mapM (load . ((dir </> "archive") </>)) afiles
          else pure []
      let entries = [(cmId (scCard (ceSurface e)), e) | Right e <- results]
          failures = [f | Left f <- results <> archived]
          versions =
            Map.fromListWith (flip (<>)) $
              [(cid, [e]) | (cid, e) <- entries]
                <> [(cmId (scCard (ceSurface e)), [e]) | Right e <- archived]
      pure (Catalog (Map.fromList entries) versions, failures)
  where
    load path = do
      bs <- BS.readFile path
      case parseSurfaceYaml bs of
        Left err -> pure (Left (path, err))
        Right surface -> do
          snapshots <- loadSnapshots (repoRoot path) surface
          pure (Right (CatalogEntry path surface (compile (CompileOptions []) surface) (verifyCardProvenance snapshots surface)))
    -- snapshot paths in fixtures are repo-relative ("fixtures/sources/..."):
    -- the cards directory is <root>/fixtures/cards
    repoRoot path = takeDirectory (takeDirectory (takeDirectory path))
    loadSnapshots root surface =
      Map.fromList . concat
        <$> mapM
          ( \src -> case srcSnapshotPath src of
              Nothing -> pure []
              Just rel -> do
                let full = root </> rel
                exists <- doesFileExist full
                if exists then (\b -> [(srcId src, b)]) <$> BS.readFile full else pure []
          )
          (scSources surface)

-- | Scenario fixtures loaded from a directory (keyed by @id@ or file name).
newtype ScenarioCatalog = ScenarioCatalog {scenarioEntries :: Map Text (FilePath, Scenario)}

emptyScenarioCatalog :: ScenarioCatalog
emptyScenarioCatalog = ScenarioCatalog Map.empty

lookupScenario :: Text -> ScenarioCatalog -> Maybe (FilePath, Scenario)
lookupScenario sid = Map.lookup sid . scenarioEntries

loadScenarioCatalog :: FilePath -> IO (ScenarioCatalog, [(FilePath, Text)])
loadScenarioCatalog dir = do
  exists <- doesDirectoryExist dir
  if not exists
    then pure (emptyScenarioCatalog, [])
    else do
      files <- sort . filter (".yaml" `isSuffixOf`) <$> listDirectory dir
      results <- mapM (load . (dir </>)) files
      pure (ScenarioCatalog (Map.fromList [(k, v) | Right (k, v) <- results]), [f | Left f <- results])
  where
    load path = do
      bs <- BS.readFile path
      pure $ case Yaml.decodeEither' bs of
        Left err -> Left (path, T.pack (Yaml.prettyPrintParseException err))
        Right s -> Right (maybe (T.pack (takeBaseName path)) id (snId s), (path, s))
