-- | Card catalog: Surface DSL files loaded from a directory at startup and
-- compiled once. The API never fetches or mutates cards at request time.
module CardApi.Catalog
  ( Catalog (..)
  , CatalogEntry (..)
  , loadCatalog
  , emptyCatalog
  , lookupCard
  ) where

import CardEngine.Compile (CompileOptions (..), compile)
import CardEngine.Compile.Error (CompileError)
import CardEngine.Core.Program (CoreProgram (..))
import CardEngine.Surface.Parse (parseSurfaceYaml)
import CardEngine.Surface.Types (CardMeta (..), SurfaceCard (..))
import CardEngine.Types.Ids (CardId (..))
import Data.ByteString qualified as BS
import Data.List (isSuffixOf, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import System.Directory (doesDirectoryExist, listDirectory)
import System.FilePath ((</>))

data CatalogEntry = CatalogEntry
  { cePath :: FilePath
  , ceSurface :: SurfaceCard
  , ceProgram :: Either [CompileError] CoreProgram
  -- ^ Compiled without assumptions; 'Left' when the spec has unresolved
  -- values or errors (still listed, as a draft).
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
      pure $ case parseSurfaceYaml bs of
        Left err -> Left (path, err)
        Right surface -> Right (CatalogEntry path surface (compile (CompileOptions []) surface))
