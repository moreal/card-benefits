module CardEngine.VersionSpec (spec) where

import CardEngine.Version
import Test.Hspec

spec :: Spec
spec = describe "CardEngine.Version" $ do
  it "exposes a non-empty engine version" $
    engineVersion `shouldNotBe` ""
  it "starts the surface DSL at schema version 1" $
    surfaceDslVersion `shouldBe` 1
