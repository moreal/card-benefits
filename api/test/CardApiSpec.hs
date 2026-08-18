{-# LANGUAGE QuasiQuotes #-}

module CardApiSpec (spec) where

import CardApi (app)
import Test.Hspec
import Test.Hspec.Wai
import Test.Hspec.Wai.JSON (json)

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
