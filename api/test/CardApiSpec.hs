{-# LANGUAGE QuasiQuotes #-}

module CardApiSpec (spec) where

import CardApi (app, appWithCatalog)
import CardApi.Catalog (loadCatalog, loadScenarioCatalog)
import CardApi.Store (openStore, recordCatalog)
import Data.Aeson (Value (..), decode)
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString.Lazy qualified as BL
import Network.HTTP.Types (hContentType)
import Network.Wai (Application)
import System.Directory (doesDirectoryExist, getCurrentDirectory)
import System.FilePath (takeDirectory, (</>))
import Test.Hspec
import Test.Hspec.Wai
import Test.Hspec.Wai.JSON (json)

postJson :: BL.ByteString -> BL.ByteString -> WaiSession st SResponse
postJson path = request "POST" (BL.toStrict path) [(hContentType, "application/json")]

catalogApp :: IO Application
catalogApp = do
  dir <- fixturesDir
  (catalog, failures) <- loadCatalog (dir </> "cards")
  (scenarios, sFailures) <- loadScenarioCatalog (dir </> "scenarios")
  store <- openStore ":memory:"
  recordCatalog store catalog scenarios
  if null failures && null sFailures then pure (appWithCatalog catalog scenarios (Just store)) else fail (show (failures, sFailures))

fixturesDir :: IO FilePath
fixturesDir = getCurrentDirectory >>= go (6 :: Int)
  where
    go 0 _ = fail "fixtures/ not found"
    go n d = do
      ok <- doesDirectoryExist (d </> "fixtures")
      if ok then pure (d </> "fixtures") else go (n - 1) (takeDirectory d)

spec :: Spec
spec = do
  with catalogApp $ describe "catalog" $ do
    it "lists the seed cards with their verification status" $ do
      r <- get "/cards"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        case KM.lookup "cards" o of
          Just (Array cards) -> length cards `shouldSatisfy` (>= 2)
          other -> expectationFailure (show other)
    it "returns a card's surface and compiled program" $ do
      r <- get "/cards/shinhan-happy"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "verification_status" o `shouldBe` Just (String "verified")
        KM.lookup "source_status" o `shouldBe` Just (String "current")
    it "404s on unknown cards" $
      get "/cards/nope" `shouldRespondWith` 404
    it "lists card versions (current + archived) and serves one by hash" $ do
      r <- get "/cards/shinhan-happy/versions"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        case KM.lookup "versions" o of
          Just (Array vs) -> do
            length vs `shouldBe` 2
            let currents = [c | Object v <- foldr (:) [] vs, Just (Bool c) <- [KM.lookup "current" v]]
            length (filter id currents) `shouldBe` 1
          other -> expectationFailure (show other)
      get "/cards/shinhan-happy/versions/nope" `shouldRespondWith` 404
    it "records runs and serves them back" $ do
      r <- postJson "/compare" "{\"cards\":[\"shinhan-happy\"],\"scenario_id\":\"motivating-ai-household\",\"mode\":\"verified\"}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.member "run_id" o `shouldBe` True
      rs <- get "/runs"
      liftIO $ do
        let Just (Object o) = decode (simpleBody rs)
        case KM.lookup "runs" o of
          Just (Array xs) -> length xs `shouldSatisfy` (>= 1)
          other -> expectationFailure (show other)
      get "/runs/1" `shouldRespondWith` 200
      get "/runs/999999" `shouldRespondWith` 404
    it "flags cards that compile only with assumptions and lists the unresolved paths" $ do
      r <- get "/cards/shinhan-air-one"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "needs_assumptions" o `shouldBe` Just (Bool True)
        case KM.lookup "unresolved" o of
          Just (Array xs) -> length xs `shouldBe` 1
          other -> expectationFailure (show other)
    it "compares a card that needs assumptions when they are supplied" $ do
      r <- postJson "/compare" "{\"cards\":[\"shinhan-happy\",{\"card_id\":\"shinhan-air-one\",\"assumptions\":[{\"path\":\"card.points.kal-miles.value_per_point\",\"value\":{\"KRW\":15}}]}],\"mode\":\"exploratory\",\"scenario_id\":\"motivating-ai-household\"}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "compared")
    it "evaluates a ledger against a catalog card" $ do
      r <- postJson "/evaluate" "{\"card_id\":\"shinhan-simple-plan\",\"environment\":{\"analysis_period\":{\"from\":\"2025-03\",\"to\":\"2025-03\"},\"fee_mode\":\"existing_portfolio\"},\"ledger\":{\"ledger_version\":1,\"events\":[{\"type\":\"purchase\",\"transaction\":{\"id\":\"t1\",\"occurred_at\":\"2025-03-05T10:00:00+09:00\",\"merchant\":\"grocery\",\"billed_amount\":{\"KRW\":100000}}}]}}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "evaluated")
        case KM.lookup "evaluation" o of
          Just (Object ev) -> KM.lookup "gross_rewards" ev `shouldBe` Just (Object (KM.fromList [("KRW", Number 1000)]))
          other -> expectationFailure (show other)
    it "evaluates verified seed cards in verified mode" $ do
      r <- postJson "/evaluate" "{\"card_id\":\"shinhan-simple-plan\",\"mode\":\"verified\",\"environment\":{\"analysis_period\":{\"from\":\"2025-03\",\"to\":\"2025-03\"}},\"ledger\":{\"ledger_version\":1,\"events\":[]}}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "evaluated")
    it "compares catalog cards on one ledger" $ do
      r <- postJson "/compare" "{\"cards\":[\"shinhan-happy\",\"shinhan-simple-plan\"],\"mode\":\"verified\",\"environment\":{\"analysis_period\":{\"from\":\"2025-03\",\"to\":\"2025-03\"},\"fee_mode\":\"existing_portfolio\",\"metric_overrides\":{\"previous-month-eligible-spend\":{\"2025-02\":{\"KRW\":800000}}}},\"ledger\":{\"ledger_version\":1,\"events\":[{\"type\":\"purchase\",\"transaction\":{\"id\":\"t1\",\"occurred_at\":\"2025-03-05T10:00:00+09:00\",\"merchant\":\"coupang\",\"billed_amount\":{\"KRW\":100000}}}]}}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "compared")
        case KM.lookup "comparison" o of
          Just (Object c) -> KM.lookup "winner" c `shouldBe` Just (String "shinhan-happy")
          other -> expectationFailure (show other)
    it "lists and serves scenario fixtures" $ do
      get "/scenarios/motivating-ai-household" `shouldRespondWith` 200
      get "/scenarios/nope" `shouldRespondWith` 404
    it "compares cards on a catalog scenario with plan overrides" $ do
      r <- postJson "/compare" "{\"cards\":[\"shinhan-happy\",\"shinhan-simple-plan\"],\"mode\":\"verified\",\"scenario_id\":\"motivating-ai-household\",\"plan_overrides\":[{\"demand\":\"chatgpt\",\"alternative\":\"chatgpt-usd\"}]}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "compared")
        case KM.lookup "comparison" o of
          Just (Object c) -> KM.lookup "winner" c `shouldBe` Just (String "shinhan-simple-plan")
          other -> expectationFailure (show other)
    it "optimizes a catalog scenario over the owned portfolio" $ do
      r <- postJson "/optimize" "{\"cards\":[\"shinhan-happy\"],\"scenario_id\":\"motivating-ai-household\"}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "optimized")
        case KM.lookup "optimization" o of
          Just (Object opt) -> KM.lookup "improvement" opt `shouldBe` Just (Object (KM.fromList [("KRW", Number 36000)]))
          other -> expectationFailure (show other)
    it "finds a two-card portfolio with a per-demand routing" $ do
      r <- postJson "/portfolio" "{\"cards\":[\"shinhan-happy\",\"shinhan-simple-plan\"],\"scenario_id\":\"motivating-ai-household\",\"exhaustive_limit\":12}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "portfolio")
        case KM.lookup "portfolio" o of
          Just (Object p) -> do
            case KM.lookup "best" p of
              Just (Object b) -> do
                KM.lookup "exhaustive" b `shouldBe` Just (Bool True)
                case KM.lookup "assignment" b of
                  Just (Array _) -> pure ()
                  other -> expectationFailure (show other)
              other -> expectationFailure (show other)
            KM.lookup "pairs_evaluated" p `shouldBe` Just (Number 1)
          other -> expectationFailure (show other)
    it "analyzes a 1D break-even range on a catalog scenario" $ do
      r <- postJson "/analyze/range" "{\"cards\":[\"shinhan-happy\",\"shinhan-simple-plan\"],\"scenario_id\":\"motivating-ai-household\",\"x\":{\"demand\":\"living\",\"from\":{\"KRW\":0},\"to\":{\"KRW\":400000}},\"options\":{\"resolution\":{\"KRW\":10000}}}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "analyzed")
        KM.lookup "dimensions" o `shouldBe` Just (Number 1)
    it "refuses verified-mode evaluation of an unverified inline card" $ do
      r <- postJson "/evaluate" "{\"spec_yaml\":\"dsl_version: 1\\ncard:\\n  id: t\\n  display_name: T\\nbenefits:\\n  - id: b\\n    when: {merchant: x}\\n    reward: {percentage_off: 0.05}\\n\",\"mode\":\"verified\",\"environment\":{\"analysis_period\":{\"from\":\"2025-03\",\"to\":\"2025-03\"}},\"ledger\":{\"ledger_version\":1,\"events\":[]}}"
      liftIO $ do
        let Just (Object o) = decode (simpleBody r)
        KM.lookup "status" o `shouldBe` Just (String "failed")
      pure ()
  with (pure app) $ do
    describe "GET /health"
      $ it "responds ok"
      $ get "/health" `shouldRespondWith` [json|{status: "ok"}|]
    describe "GET /version"
      $ it "reports engine and DSL versions"
      $ get "/version"
        `shouldRespondWith` [json|{engine_version: "0.1.0", surface_dsl_version: 1, core_semantics_version: 1, compiler_version: "0.1.0"}|]
    describe "unknown route"
      $ it "returns 404"
      $ get "/nope" `shouldRespondWith` 404
    describe "POST /cards/compile" $ do
      it "compiles a valid spec and reports verification status" $ do
        r <- postJson "/cards/compile" "{\"spec_yaml\": \"dsl_version: 1\\ncard:\\n  id: t\\n  display_name: T\\nbenefits:\\n  - id: b\\n    when: {merchant: x}\\n    reward: {percentage_off: 0.05}\\n\"}"
        liftIO $ do
          let Just (Object o) = decode (simpleBody r)
          KM.lookup "status" o `shouldBe` Just (String "compiled")
          KM.lookup "verification_status" o `shouldBe` Just (String "unverified_provenance")
      it "returns typed errors for unresolved semantics" $ do
        r <- postJson "/cards/compile" "{\"spec_yaml\": \"dsl_version: 1\\ncard:\\n  id: t\\n  display_name: T\\nbenefits:\\n  - id: b\\n    when: {merchant: x}\\n    reward: {unresolved: {reason: illegible}}\\n\"}"
        liftIO $ do
          let Just (Object o) = decode (simpleBody r)
          KM.lookup "status" o `shouldBe` Just (String "failed")
          case KM.lookup "errors" o of
            Just (Array errs) -> length errs `shouldBe` 1
            other -> expectationFailure (show other)
        pure ()
      it "rejects requests without a spec" $
        postJson "/cards/compile" "{}" `shouldRespondWith` 422
      it "rejects malformed request bodies" $
        postJson "/cards/compile" "not json" `shouldRespondWith` 400
      it "only accepts POST" $
        get "/cards/compile" `shouldRespondWith` 405
