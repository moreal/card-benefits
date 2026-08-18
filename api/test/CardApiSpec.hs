{-# LANGUAGE QuasiQuotes #-}

module CardApiSpec (spec) where

import CardApi (app)
import Data.Aeson (Value (..), decode)
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString.Lazy qualified as BL
import Network.HTTP.Types (hContentType)
import Test.Hspec
import Test.Hspec.Wai
import Test.Hspec.Wai.JSON (json)

postJson :: BL.ByteString -> BL.ByteString -> WaiSession st SResponse
postJson path = request "POST" (BL.toStrict path) [(hContentType, "application/json")]

spec :: Spec
spec = with (pure app) $ do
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
