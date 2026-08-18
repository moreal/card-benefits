module Main (main) where

import CardApi (appWithCatalog)
import CardApi.Catalog (Catalog (..), ScenarioCatalog (..), loadCatalog, loadScenarioCatalog)
import Data.Map.Strict qualified as Map
import Network.Wai.Handler.Warp (run)
import System.Environment (lookupEnv)

main :: IO ()
main = do
  dir <- maybe "fixtures/cards" id <$> lookupEnv "CARD_FIXTURES_DIR"
  scenarioDir <- maybe "fixtures/scenarios" id <$> lookupEnv "SCENARIO_FIXTURES_DIR"
  port <- maybe 8080 read <$> lookupEnv "PORT"
  (catalog, failures) <- loadCatalog dir
  (scenarios, sFailures) <- loadScenarioCatalog scenarioDir
  putStrLn ("card-api: loaded " <> show (Map.size (catalogEntries catalog)) <> " card(s) from " <> dir)
  mapM_ (\(path, err) -> putStrLn ("  ! " <> path <> ": " <> show err)) failures
  putStrLn ("card-api: loaded " <> show (Map.size (scenarioEntries scenarios)) <> " scenario(s) from " <> scenarioDir)
  mapM_ (\(path, err) -> putStrLn ("  ! " <> path <> ": " <> show err)) sFailures
  putStrLn ("card-api listening on http://127.0.0.1:" <> show port)
  run port (appWithCatalog catalog scenarios)
