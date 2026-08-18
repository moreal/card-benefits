-- | Simple relational persistence (ARCHITECTURE.md §49): card versions,
-- source snapshots, scenarios, and every engine run (evaluation, comparison,
-- optimisation, range analysis) with the versions it was computed against.
--
-- SQLite via sqlite-simple. Nothing here participates in calculation; the
-- store only records inputs' hashes/versions and results for reproducibility.
module CardApi.Store
  ( Store
  , openStore
  , closeStore
  , recordCatalog
  , recordRun
  , listRuns
  , getRun
  , RunRecord (..)
  ) where

import CardApi.Catalog
import CardEngine.Core.Program (CoreProgram (..), ProgramVersion (..))
import CardEngine.Surface.Types (SurfaceCard (..))
import CardEngine.Types.Ids (CardId (..), SourceId (..))
import CardEngine.Types.Provenance (SourceRef (..))
import Data.Aeson (ToJSON (..), Value, decode, encode, object, (.=))
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (UTCTime, getCurrentTime)
import Data.Time.Format.ISO8601 (iso8601Show)
import Database.SQLite.Simple

newtype Store = Store Connection

openStore :: FilePath -> IO Store
openStore path = do
  conn <- open path
  execute_ conn "CREATE TABLE IF NOT EXISTS card_versions (card_id TEXT NOT NULL, card_program_version TEXT NOT NULL, verification_status TEXT, path TEXT NOT NULL, source_snapshot_ids TEXT NOT NULL, current INTEGER NOT NULL, loaded_at TEXT NOT NULL, PRIMARY KEY (card_id, card_program_version))"
  execute_ conn "CREATE TABLE IF NOT EXISTS source_snapshots (source_id TEXT NOT NULL, url TEXT NOT NULL, content_hash TEXT, fetched_at TEXT, snapshot_path TEXT, PRIMARY KEY (source_id, content_hash))"
  execute_ conn "CREATE TABLE IF NOT EXISTS scenarios (scenario_id TEXT PRIMARY KEY, path TEXT NOT NULL, loaded_at TEXT NOT NULL)"
  execute_ conn "CREATE TABLE IF NOT EXISTS runs (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL, kind TEXT NOT NULL, engine_version TEXT NOT NULL, card_program_versions TEXT NOT NULL, request_json TEXT NOT NULL, summary_json TEXT NOT NULL, result_json TEXT NOT NULL)"
  pure (Store conn)

closeStore :: Store -> IO ()
closeStore (Store conn) = close conn

now :: IO Text
now = T.pack . iso8601Show <$> (getCurrentTime :: IO UTCTime)

-- | Record the loaded catalog (idempotent upserts).
recordCatalog :: Store -> Catalog -> ScenarioCatalog -> IO ()
recordCatalog (Store conn) catalog scenarios = do
  ts <- now
  let currentHash e = entryVersionHash e
  mapM_
    ( \(cid, entries) ->
        mapM_
          ( \e -> do
              let isCurrent = fmap entryVersionHash (lookupCard cid catalog) == Just (entryVersionHash e)
                  status = either (const Nothing) (Just . T.pack . show . cpStatus) (ceProgram e)
                  snaps = either (const []) (map unSourceId . pvSourceSnapshotIds . cpVersion) (ceProgram e)
              execute
                conn
                "INSERT OR REPLACE INTO card_versions (card_id, card_program_version, verification_status, path, source_snapshot_ids, current, loaded_at) VALUES (?,?,?,?,?,?,?)"
                (unCardId cid, currentHash e, status, catPath e, T.intercalate "," snaps, if isCurrent then 1 :: Int else 0, ts)
              mapM_
                ( \src ->
                    execute
                      conn
                      "INSERT OR REPLACE INTO source_snapshots (source_id, url, content_hash, fetched_at, snapshot_path) VALUES (?,?,?,?,?)"
                      (unSourceId (srcId src), srcUrl src, srcContentHash src, fmap (T.pack . iso8601Show) (srcFetchedAt src), srcSnapshotPath src)
                )
                (scSources (ceSurface e))
          )
          entries
    )
    (Map.toList (catalogVersions catalog))
  mapM_
    (\(sid, (path, _)) -> execute conn "INSERT OR REPLACE INTO scenarios (scenario_id, path, loaded_at) VALUES (?,?,?)" (sid, path, ts))
    (Map.toList (scenarioEntries scenarios))

data RunRecord = RunRecord
  { rrId :: Int
  , rrCreatedAt :: Text
  , rrKind :: Text
  , rrEngineVersion :: Text
  , rrCardProgramVersions :: Value
  , rrSummary :: Value
  , rrResult :: Maybe Value
  }

instance ToJSON RunRecord where
  toJSON r =
    object
      ( [ "id" .= rrId r
        , "created_at" .= rrCreatedAt r
        , "kind" .= rrKind r
        , "engine_version" .= rrEngineVersion r
        , "card_program_versions" .= rrCardProgramVersions r
        , "summary" .= rrSummary r
        ]
          <> maybe [] (\v -> ["result" .= v]) (rrResult r)
      )

-- | Persist one engine run. Returns the run id.
recordRun :: Store -> Text -> Text -> [CoreProgram] -> Value -> Value -> Value -> IO Int
recordRun (Store conn) kind engineVersion programs request summary result = do
  ts <- now
  let versions = toJSON [object ["card_id" .= cpCardId p, "card_program_version" .= pvSpecHash (cpVersion p)] | p <- programs]
  execute
    conn
    "INSERT INTO runs (created_at, kind, engine_version, card_program_versions, request_json, summary_json, result_json) VALUES (?,?,?,?,?,?,?)"
    (ts, kind, engineVersion, lbs versions, lbs request, lbs summary, lbs result)
  fromIntegral <$> lastInsertRowId conn
  where
    lbs :: Value -> Text
    lbs = decodeUtf8 . BL.toStrict . encode

listRuns :: Store -> Int -> IO [RunRecord]
listRuns (Store conn) limit = do
  rows <- query conn "SELECT id, created_at, kind, engine_version, card_program_versions, summary_json FROM runs ORDER BY id DESC LIMIT ?" (Only limit)
  pure [RunRecord i c k ev (parse v) (parse s) Nothing | (i, c, k, ev, v, s) <- rows]

getRun :: Store -> Int -> IO (Maybe RunRecord)
getRun (Store conn) rid = do
  rows <- query conn "SELECT id, created_at, kind, engine_version, card_program_versions, summary_json, result_json FROM runs WHERE id = ?" (Only rid)
  pure $ case rows of
    ((i, c, k, ev, v, s, r) : _) -> Just (RunRecord i c k ev (parse v) (parse s) (Just (parse r)))
    [] -> Nothing

parse :: Text -> Value
parse t = maybe (toJSON t) id (decode (BL.fromStrict (encodeUtf8 t)))
