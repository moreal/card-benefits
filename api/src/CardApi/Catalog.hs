-- | Card catalog: Surface DSL files loaded from a directory at startup and
-- compiled once. The API never fetches or mutates cards at request time.
module CardApi.Catalog
  ( Catalog (..)
  , CatalogEntry (..)
  , loadCatalog
  , emptyCatalog
  , lookupCard
  , ScenarioCatalog (..)
  , loadScenarioCatalog
  , emptyScenarioCatalog
  , lookupScenario
  ) where

import CardEngine.Compile (CompileOptions (..), compile)
import CardEngine.Compile.Error (CompileError)
import CardEngine.Core.Program (CoreProgram (..))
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

newtype Catalog = Catalog {catalogEntries :: Map CardId CatalogEntry}

emptyCatalog :: Catalog
emptyCatalog = Catalog Map.empty

lookupCard :: CardId -> Catalog -> Maybe CatalogEntry
lookupCard cid = Map.lookup cid . catalogEntries

-- | Load every @*.yaml@ card in the directory (non-recursive). Files that do
-- not parse are reported and skipped; files that parse but do not compile
-- are kept as drafts.
loadCatalog :: FilePath -> IO (Catalog, [(FilePath, CompileError)])
loadCatalog dir = do
  exists <- doesDirectoryExist dir
  if not exists
    then pure (emptyCatalog, [])
    else do
      files <- sort . filter (".yaml" `isSuffixOf`) <$> listDirectory dir
      results <- mapM (load . (dir </>)) files
      let entries = [(cmId (scCard (ceSurface e)), e) | Right e <- results]
          failures = [f | Left f <- results]
      pure (Catalog (Map.fromList entries), failures)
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
