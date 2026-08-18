-- | The LLM-extractor draft (fixtures/cards/drafts) is a real Surface DSL
-- document: it parses, its only compile errors are unresolved values, it
-- compiles as assumption-based once the caller supplies those, and it stays
-- out of verified evaluation.
module CardEngine.DraftSpec (spec) where

import CardEngine.Compile
import CardEngine.Compile.Error
import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error (EvalError (..))
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Surface.Validate (validateSurface)
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus (..))
import CardEngine.Types.Time
import Data.Aeson (object, (.=))
import Data.Map.Strict qualified as Map
import EvalTestUtil
import Test.Hspec
import TestUtil

spec :: Spec
spec = describe "extractor draft (fixtures/cards/drafts/shinhan-happy.draft.yaml)" $ do
  draft <- runIO (loadSurfaceFixture "cards/drafts/shinhan-happy.draft.yaml")
  it "parses and passes structural/reference validation" $
    validateSurface draft `shouldBe` []
  it "compiles only up to its unresolved values (never silently)" $
    case compile defaultCompileOptions draft of
      Right _ -> expectationFailure "a draft with unresolved values must not compile without assumptions"
      Left errs -> do
        map (errorCode . ceKind) errs `shouldSatisfy` all (== "unresolved_source_value")
        map cePath errs `shouldBe` [SpecPath ["fees", "annual-fee", "amount"]]
  it "compiles as assumption-based with an explicit assumption and refuses verified evaluation" $ do
    let assumption = Assumption (SpecPath ["fees", "annual-fee", "amount"]) (object ["KRW" .= (0 :: Int)]) (Just "annual fee taken from the product API (0)")
    case compile (CompileOptions [assumption]) draft of
      Left errs -> expectationFailure (show errs)
      Right p -> do
        cpStatus p `shouldBe` AssumptionBased
        evaluateVerified defaultEnvironment p (ledgerOf []) `shouldBe` Left (ProgramNotVerified AssumptionBased)
        -- and it reproduces the hand-authored card on the G1 ledger (₩150 + ₩400, third exhausted)
        let env = (mkEnv (2025, 3) (2025, 3)){envMetricOverrides = Map.singleton (MetricId "previous-month-eligible-spend") (Map.singleton (MonthKey 2025 2) (krw 650000))}
            e = evalOkWith env p (ledgerOf [PurchasePosted (purchase "t1" "2025-03-01T10:00:00+09:00" "coupang" 3000), PurchasePosted (purchase "t2" "2025-03-02T10:00:00+09:00" "coupang" 8000), PurchasePosted (purchase "t3" "2025-03-03T10:00:00+09:00" "coupang" 100000)])
        evGrossRewards e `shouldBe` krw 550
        map aaPath (emAssumptions (evMeta e)) `shouldBe` [SpecPath ["fees", "annual-fee", "amount"]]
  it "never carries verified provenance" $
    show draft `shouldNotContain` "ProvenanceVerified"
