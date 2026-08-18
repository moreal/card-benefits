-- | Phase 4: basic evaluator semantics — percentage/fixed rewards, per-
-- transaction and per-period caps, traces, fees, determinism.
module CardEngine.Eval.BasicSpec (spec) where

import CardEngine.Core.Program
import CardEngine.Eval.Environment
import CardEngine.Eval.Error
import CardEngine.Eval.Evaluate
import CardEngine.Eval.Result
import CardEngine.Eval.Trace
import CardEngine.Types.Ids
import CardEngine.Types.Ledger
import CardEngine.Types.Money
import CardEngine.Types.Provenance (VerificationStatus (..))
import CardEngine.Types.Time
import CardEngine.Types.Transaction (Transaction (..))
import Data.Aeson (encode)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import Data.Time (fromGregorian)
import EvalTestUtil
import Test.Hspec

fivePercent :: [String]
fivePercent =
  simpleCardHeader
    <> [ "benefits:"
       , "  - id: five"
       , "    when: {merchant: shop}"
       , "    reward: {percentage_off: 0.05}"
       ]

spec :: Spec
spec = describe "CardEngine.Eval basic semantics" $ do
  describe "percentage rewards" $ do
    it "rewards 5% of a matching domestic transaction, rounding down" $ do
      let p = programFromYaml fivePercent
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 12345)])
      evGrossRewards e `shouldBe` krw 617
      evDiscounts e `shouldBe` krw 617
      evCashback e `shouldBe` krw 0
      evNetCardValue e `shouldBe` krw 617
      rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "five", krw 617)]
    it "explains non-matching transactions" $ do
      let p = programFromYaml fivePercent
          e = evalOk p (ledgerOf [PurchasePosted (purchase "t1" "2025-03-05T10:00:00+09:00" "other" 10000)])
      evGrossRewards e `shouldBe` krw 0
      outcomeFor "t1" "five" e `shouldBe` Just NotMatched
    it "honours the rounding directive" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: r", "    when: {merchant: shop}", "    reward: {percentage_off: 0.05, rounding: round_half_up}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 12350)])
      evGrossRewards e `shouldBe` krw 618

  describe "fixed rewards" $ do
    it "grants fixed discounts and never more than the billed amount" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: fixed", "    when: {merchant: shop}", "    reward: {fixed_discount: {KRW: 3000}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 7890), PurchasePosted (purchaseAt "t2" "2025-03-06T10:00:00+09:00" 1000)])
      rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "fixed", krw 3000), (TransactionId "t2", RuleId "fixed", krw 1000)]
    it "separates cashback from discounts in totals" $ do
      let p = programFromYaml (simpleCardHeader <> ["benefits:", "  - id: cb", "    when: {merchant: shop}", "    reward: {fixed_cashback: {KRW: 500}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 7890)])
      evCashback e `shouldBe` krw 500
      evDiscounts e `shouldBe` krw 0
      evGrossRewards e `shouldBe` krw 500

  describe "per-transaction cap" $ do
    it "caps each transaction's reward and records both raw and capped amounts" $ do
      let p = programFromYaml (fivePercent <> ["    limits: {per_transaction_reward: {KRW: 5000}}"])
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 200000), PurchasePosted (purchaseAt "t2" "2025-03-06T10:00:00+09:00" 60000)])
      rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "five", krw 5000), (TransactionId "t2", RuleId "five", krw 3000)]
      case outcomeFor "t1" "five" e of
        Just (Rewarded d) -> do
          rdRawReward d `shouldBe` krw 10000
          rdPerTransactionCap d `shouldBe` Just (krw 5000)
          rdAfterTransactionCap d `shouldBe` krw 5000
        other -> expectationFailure (show other)

  describe "per-period cap" $ do
    let capped = fivePercent <> ["    limits: {per_period_reward: {period: calendar_month, max: {KRW: 4000}}}"]
    it "stops rewarding once the monthly rule cap is exhausted and explains why" $ do
      let p = programFromYaml capped
          e =
            evalOk
              p
              ( ledgerOf
                  [ PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 60000) -- 3000
                  , PurchasePosted (purchaseAt "t2" "2025-03-06T10:00:00+09:00" 60000) -- 1000 (cap)
                  , PurchasePosted (purchaseAt "t3" "2025-03-07T10:00:00+09:00" 60000) -- 0
                  ]
              )
      rewardedAmounts e `shouldBe` [(TransactionId "t1", RuleId "five", krw 3000), (TransactionId "t2", RuleId "five", krw 1000)]
      case outcomeFor "t3" "five" e of
        Just (ZeroReward PeriodCapExhausted d) -> rdPeriodCapRemainingBefore d `shouldBe` Just (krw 0)
        other -> expectationFailure (show other)
    it "resets the cap in the next calendar month" $ do
      let p = programFromYaml capped
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-31T23:00:00+09:00" 100000), PurchasePosted (purchaseAt "t2" "2025-04-01T00:30:00+09:00" 100000)])
      map psGrossRewards (evPeriods e) `shouldBe` [krw 4000, krw 4000]
      map psPeriod (evPeriods e) `shouldBe` [MonthKey 2025 3, MonthKey 2025 4]

  describe "analysis period" $ do
    it "derives the period from the ledger when not given" $ do
      let p = programFromYaml fivePercent
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-02-05T10:00:00+09:00" 1000), PurchasePosted (purchaseAt "t2" "2025-04-05T10:00:00+09:00" 1000)])
      map psPeriod (evPeriods e) `shouldBe` [MonthKey 2025 2, MonthKey 2025 3, MonthKey 2025 4]
      emAnalysisPeriod (evMeta e) `shouldBe` (MonthKey 2025 2, MonthKey 2025 4)
    it "skips transactions outside an explicit period and says so" $ do
      let p = programFromYaml fivePercent
          e = evalOkWith (mkEnv (2025, 3) (2025, 3)) p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-02-05T10:00:00+09:00" 1000), PurchasePosted (purchaseAt "t2" "2025-03-05T10:00:00+09:00" 1000)])
      evGrossRewards e `shouldBe` krw 50
      [t | TransactionSkipped t OutsideAnalysisPeriod <- evTrace e] `shouldBe` [TransactionId "t1"]
    it "fails explicitly on an empty ledger without an explicit period" $
      evaluate defaultEnvironment (programFromYaml fivePercent) (ledgerOf []) `shouldBe` Left EmptyAnalysisPeriod
    it "buckets by the issuer's calendar (KST), not UTC" $ do
      let p = programFromYaml fivePercent
          e = evalOk p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-31T20:00:00Z" 1000)])
      map psPeriod (evPeriods e) `shouldBe` [MonthKey 2025 4]

  describe "fees" $ do
    let withFee = fivePercent <> ["fees:", "  - {id: annual, kind: annual_fee, amount: {KRW: 10000}}"]
    it "charges the annual fee once per started year in acquisition mode" $ do
      let p = programFromYaml withFee
          e12 = evalOkWith (mkEnv (2025, 1) (2025, 12)) p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100000)])
          e13 = evalOkWith (mkEnv (2025, 1) (2026, 1)) p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100000)])
      evCardFees e12 `shouldBe` krw 10000
      evNetCardValue e12 `shouldBe` krw (-5000)
      evCardFees e13 `shouldBe` krw 20000
      [n | FeeCharged _ _ _ n <- evTrace e12] `shouldBe` [1]
    it "treats the current fee as sunk in existing-portfolio mode" $ do
      let p = programFromYaml withFee
          env = (mkEnv (2025, 1) (2025, 12)){envFeeMode = ExistingPortfolioMode}
          e = evalOkWith env p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100000)])
      evCardFees e `shouldBe` krw 0
    it "charges renewals whose anniversary falls inside the horizon" $ do
      let p = programFromYaml withFee
          env = (mkEnv (2025, 1) (2025, 12)){envFeeMode = ExistingPortfolioMode, envCardAnniversary = Just (fromGregorian 2024 6 15)}
          e = evalOkWith env p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100000)])
      evCardFees e `shouldBe` krw 10000

  describe "determinism and consistency" $ do
    let ledger = ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 12345), PurchasePosted (purchaseAt "t2" "2025-03-05T10:00:00+09:00" 999)]
    it "returns byte-identical results for identical inputs" $ do
      let p = programFromYaml fivePercent
      encode (evalOk p ledger) `shouldBe` encode (evalOk p ledger)
    it "keeps trace reward deltas consistent with the gross reward" $ do
      let e = evalOk (programFromYaml fivePercent) ledger
          deltas = mapMaybe traceRewardDelta (evTrace e)
      sum (map moneyMinorUnits deltas) `shouldBe` moneyMinorUnits (evGrossRewards e)
    it "reports engine, semantics, program version, and status in meta" $ do
      let p = programFromYaml fivePercent
          e = evalOk p ledger
      emCardProgramVersion (evMeta e) `shouldBe` pvSpecHash (cpVersion p)
      emVerificationStatus (evMeta e) `shouldBe` UnverifiedProvenance
      emCoreSemanticsVersion (evMeta e) `shouldBe` 1

  describe "verified endpoint"
    $ it "refuses programs that are not verified"
    $ evaluateVerified defaultEnvironment (programFromYaml fivePercent) (ledgerOf []) `shouldBe` Left (ProgramNotVerified UnverifiedProvenance)

  describe "ledger checks" $ do
    it "rejects billed amounts in another currency when no FX quote is supplied" $ do
      let t = (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100){txBilledAmount = usdCents 100}
      evaluate defaultEnvironment (programFromYaml fivePercent) (ledgerOf [PurchasePosted t]) `shouldBe` Left (MissingFxQuote (TransactionId "t1") USD KRW)
    it "surfaces structural ledger errors" $
      evaluate defaultEnvironment (programFromYaml fivePercent) (ledgerOf [reversalOf "r" "ghost" "2025-03-05T10:00:00+09:00"])
        `shouldBe` Left (LedgerInvalid (UnknownReversalTarget (ReversalId "r") (TransactionId "ghost")))
    it "requires the card's date basis to be present on every transaction" $ do
      let p = programFromYaml (["dsl_version: 1", "card: {id: c, display_name: C, date_basis: posted_date}", "benefits:", "  - {id: r, when: {merchant: shop}, reward: {percentage_off: 0.05}}"])
      evaluate defaultEnvironment p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 100)]) `shouldBe` Left (MissingTransactionDate (TransactionId "t1") PostedDate)

  describe "period summaries" $
    it "lists rule totals and empty months" $ do
      let p = programFromYaml fivePercent
          e = evalOkWith (mkEnv (2025, 3) (2025, 4)) p (ledgerOf [PurchasePosted (purchaseAt "t1" "2025-03-05T10:00:00+09:00" 10000)])
      map (Map.toList . psRuleTotals) (evPeriods e) `shouldBe` [[(RuleId "five", krw 500)], []]
