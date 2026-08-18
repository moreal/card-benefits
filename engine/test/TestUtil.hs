-- | Helpers shared by test modules.
module TestUtil
  ( fixturePath
  , readFixture
  , loadSurfaceFixture
  , inst
  , unsafeRight
  ) where

import CardEngine.Surface.Parse (parseSurfaceYaml)
import CardEngine.Surface.Types (SurfaceCard)
import CardEngine.Types.Time (Instant, parseInstant)
import Data.ByteString qualified as BS
import Data.Text qualified as T
import System.Directory (doesDirectoryExist, getCurrentDirectory)
import System.FilePath (takeDirectory, (</>))

-- | Locate the repository's fixtures directory by walking up from the CWD
-- (cabal runs tests from the package directory).
fixturesRoot :: IO FilePath
fixturesRoot = getCurrentDirectory >>= go (8 :: Int)
  where
    go 0 _ = fail "could not locate fixtures/ directory"
    go n dir = do
      ok <- doesDirectoryExist (dir </> "fixtures")
      if ok then pure (dir </> "fixtures") else go (n - 1) (takeDirectory dir)

fixturePath :: FilePath -> IO FilePath
fixturePath rel = (</> rel) <$> fixturesRoot

readFixture :: FilePath -> IO BS.ByteString
readFixture rel = fixturePath rel >>= BS.readFile

loadSurfaceFixture :: FilePath -> IO SurfaceCard
loadSurfaceFixture rel = do
  bs <- readFixture rel
  either (fail . show) pure (parseSurfaceYaml bs)

inst :: String -> Instant
inst s = either (error . show) id (parseInstant (T.pack s))

unsafeRight :: Show e => Either e a -> a
unsafeRight = either (error . show) id
