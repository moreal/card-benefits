# /goal — Typed Credit Card Benefit Analysis Engine

Build a production-minded proof of concept for a web application that converts credit-card benefit terms into an executable, typed DSL; evaluates cards against real or hypothetical spending; compares cards across ranges of spending; and recommends better payment strategies **without inventing new consumption**.

The first vertical slice must support and compare these two seed cards:

- Shinhan Card 국민행복  
  `https://www.shinhancard.com/pconts/html/card/apply/credit/1200235_2207.html`
- Shinhan Card Simple Plan  
  `https://www.shinhancard.com/pconts/html/card/apply/credit/1237253_2207.html`

These cards are intentionally chosen because together they exercise most of the hard parts of the domain: previous-month spend tiers, shared monthly benefit pools, per-transaction caps, monthly transaction-count limits, chronological selection, fixed discounts, percentage discounts, annual fees, domestic/overseas transactions, overseas fees, and different treatment of transaction dates.

Do not build a generic “card recommendation page” first. Build a **correct executable semantics** first, then make the web UI a projection of that engine.

---

## 1. Product thesis

A credit-card benefit table is not sufficient to model a real card.

A card is better understood as a small stateful program over a ledger:

```text
Card Terms
   ↓
Surface DSL
   ↓ compile + validate
Typed Core Program
   ↓
Ledger / Spending Scenario
   ↓
Deterministic Evaluator
   ↓
Benefit + Fees + Explanation Trace
```

A comparison engine then evaluates multiple programs over the same spending demand:

```text
Spend Scenario + User Flexibility
              ↓
      Scenario Generator
              ↓
      Card Evaluator(s)
              ↓
  Compare / Optimize / Analyze Ranges
```

An LLM may help translate human terms into the Surface DSL, but **an LLM must never be part of the financial calculation path**.

Core principle:

> The LLM proposes rules. The compiler and verifier decide whether the rules are representable. The deterministic engine decides the money.

---

## 2. Primary user questions the system must answer

The product is successful when it can answer all of the following from the same underlying model.

### Evaluate

> Given these transactions, how much benefit would this card have produced?

### Explain

> Why was this transaction discounted, capped, ignored, or excluded?

### Compare

> Given my expected spending, which of these cards has lower net cost?

### Break-even

> At what spending amount does Card A become better than Card B?

### Sensitivity

> How does the answer change if total spending, online-shopping spend, overseas spend, or FX rate changes?

### Optimize

> Without buying anything extra, how should I assign cards, batch purchases, choose payment currency, or shift dates within allowed windows?

### Verify

> Which source sentence supports each rule used in this calculation?

The UI should eventually display recommendations such as:

```text
For monthly spend between ₩800,000 and ₩970,000,
Card A is better if the first two eligible online orders total at least ₩86,000.

If overseas SaaS spending exceeds ₩310,000/month,
Card B becomes better unless online-shopping benefit is nearly maximized.
```

The engine—not the LLM—must derive statements of this kind.

---

## 3. Non-goals for the first proof of concept

Do not attempt all of these in the first implementation:

- every Korean credit card
- scraping every issuer automatically
- bank-account aggregation
- OCR-first ingestion
- automatic merchant-category-code inference for arbitrary merchants
- tax or accounting advice
- probabilistic “AI guesses” inside benefit calculation
- arbitrary natural-language formulas at runtime
- arbitrary user-authored code
- full theorem proving
- fully general nonlinear optimization
- exact modeling of every refund/chargeback edge case from day one
- mobile apps
- Haskell in the browser

The PoC should prove that the semantics and architecture are sound with two representative cards and a small set of scenarios.

---

## 4. Hard invariants

These rules are architectural constraints, not suggestions.

### 4.1 No invented spending

The optimizer must never recommend additional consumption merely to unlock a reward.

Invalid:

```text
Spend ₩20,000 more to reach the next tier and receive ₩10,000 more discount.
```

Potentially valid:

```text
Move an already-planned ₩20,000 purchase from next week into the current permitted
window if the user explicitly marked the purchase date as flexible.
```

Model this as **demand conservation**.

For each demand item, optimization may transform only dimensions explicitly declared flexible.

Examples of allowed flexibility:

- which owned card pays
- payment currency, if merchant offers multiple choices
- purchase date within a declared interval
- batching/splitting when declared possible
- payment channel when declared interchangeable
- membership retention/cancellation when declared optional

Examples of immutable demand by default:

- whether the user needs the item
- the base quantity
- merchant, unless alternatives are explicitly provided
- required subscription level
- maximum acceptable purchase date

### 4.2 Deterministic financial semantics

For identical:

- card program version
- ledger
- FX input
- evaluation date
- engine version

the evaluator must return byte-for-byte equivalent normalized results.

### 4.3 Explicit ambiguity

If a rule cannot be determined from a source, represent it as unresolved.

Never silently turn:

```text
monthly count: 2
```

into:

```text
selection: chronological
```

unless the source establishes that selection policy.

Unresolved semantics must prevent a card from becoming “verified”.

### 4.4 Source provenance

Every material externally extracted rule must be attributable to a source snapshot.

### 4.5 No arbitrary executable DSL

The Surface DSL is data, not code. It must compile into a closed Core AST.

### 4.6 Calculation is independent of AI availability

Once a card has a verified Core Program, evaluation and comparison must work with all LLM services disabled.

---

## 5. Architecture overview

Use a monorepo with four conceptual components:

```text
repo/
  engine/          # Haskell: typed DSL, compiler, evaluator, optimizer, analysis
  extractor/       # LLM-assisted source -> Surface DSL pipeline
  api/             # application boundary around engine
  web/             # TypeScript web application
  fixtures/        # sources, cards, scenarios, expected traces
  docs/
```

The Haskell engine is the source of truth for financial semantics.

Recommended dependency direction:

```text
web
 ↓
api
 ↓
engine

extractor
 ↓
Surface DSL schema
 ↓
engine/compiler
```

`engine` must not depend on `extractor`, web code, or any LLM SDK.

---

## 6. Why Haskell

Use Haskell for the Core Engine because the domain benefits from:

- algebraic data types
- exhaustive pattern matching
- newtypes for dimensional separation
- smart constructors
- pure evaluation
- explicit effects at the boundary
- property-based testing
- a typed expression AST
- clear distinction between invalid syntax and invalid semantics

Do **not** use advanced type-system features merely because they are available.

The initial target is:

- ADTs
- newtypes
- GADTs where they materially improve expression typing
- smart constructors
- explicit validation errors

Dependent types are not required for this PoC.

The type system should make broad classes of mistakes hard to represent, but runtime validation is still necessary for values learned from external documents.

---

## 7. Two DSL layers

Do not expose the Haskell Core AST directly as the authoring format.

Use two layers.

### 7.1 Surface DSL

Goals:

- serializable as JSON/YAML
- easy for an LLM to emit
- reasonably readable by humans
- versioned
- capable of carrying provenance and unresolved values
- intentionally more verbose than the Core AST

Example:

```yaml
dsl_version: 1

card:
  id: shinhan-happy
  display_name: 신한카드 국민행복

benefit_pools:
  - id: integrated-discount
    period: calendar_month
    capacity:
      tiered:
        metric: previous-month-eligible-spend
        tiers:
          - min_inclusive: { KRW: 300000 }
            max_exclusive: { KRW: 600000 }
            value: { KRW: 10000 }
          - min_inclusive: { KRW: 600000 }
            max_exclusive: { KRW: 1000000 }
            value: { KRW: 20000 }
          - min_inclusive: { KRW: 1000000 }
            value: { KRW: 40000 }

benefits:
  - id: online-shopping
    when:
      merchant_group: major-online-malls

    reward:
      percentage_off: 0.05

    limits:
      per_transaction_reward: { KRW: 5000 }
      eligible_transactions:
        period: calendar_month
        max_count: 2
        selection: chronological

    consumes_pool: integrated-discount

    provenance:
      source_id: shinhan-happy-terms
      locator: "..."
```

The exact YAML shape may evolve during implementation. Preserve the semantics, not this precise syntax.

### 7.2 Core DSL

Goals:

- closed and typed
- unambiguous
- normalized
- executable
- unsuitable for direct LLM invention
- independent from source-document wording

Compilation:

```text
Surface DSL
  ↓ parse
Surface AST
  ↓ validate references / dimensions / required semantics
Validated Surface AST
  ↓ normalize
Core Program
```

Only a successfully compiled Core Program may be evaluated as a verified card.

---

## 8. Domain primitives

Start with explicit domain types.

Illustrative, not mandatory syntax:

```haskell
newtype CardId = CardId Text
newtype RuleId = RuleId Text
newtype PoolId = PoolId Text
newtype MetricId = MetricId Text
newtype MerchantGroupId = MerchantGroupId Text

newtype MinorUnits = MinorUnits Integer
newtype Rate = Rate Rational
newtype Count = Count Int
```

Money must not silently combine currencies.

A pragmatic initial model:

```haskell
data Currency
  = KRW
  | USD
  | CurrencyCode Text

data Money = Money
  { currency :: Currency
  , minorUnits :: Integer
  }
```

Use smart constructors and explicit conversion operations.

Do not write a generic `Num Money` instance.

Invalid:

```haskell
usd <> krw
```

Valid only after explicit conversion:

```haskell
convert fxQuote usdAmount
```

The compiler should reject monetary addition when the currencies are not statically normalized or explicitly converted.

---

## 9. Transaction and ledger model

Do not reduce a transaction to `(merchant, amount)`.

The evaluator will eventually need at least:

```haskell
data Transaction = Transaction
  { transactionId      :: TransactionId
  , occurredAt         :: ZonedTime
  , postedAt           :: Maybe ZonedTime
  , settledAt          :: Maybe ZonedTime

  , merchant           :: Merchant
  , category           :: Maybe MerchantCategory

  , originalAmount     :: Money
  , billedAmount       :: Money

  , channel            :: PaymentChannel
  , geography          :: TransactionGeography

  , attributes         :: Set TransactionAttribute
  }
```

`TransactionGeography` should express card-processing semantics, not merely user geography:

```haskell
data TransactionGeography
  = Domestic
  | Overseas
  | UnknownGeography
```

`PaymentChannel` may begin with:

```haskell
data PaymentChannel
  = DirectCard
  | AppStore
  | GooglePlay
  | NaverPay
  | KakaoPay
  | OtherChannel Text
```

This is necessary because some card benefits apply only to direct merchant billing.

### Stable ordering

Rules such as “first two eligible transactions” require deterministic ordering.

Define a canonical ordering key:

```text
(rule-specific date basis, transaction id)
```

If the source specifies posted order, use posted time.
If it specifies transaction order, use occurrence time.
If no ordering basis is known, the compiler must reject a rule that requires ordering.

---

## 10. Ledger events and refunds

Model the engine as capable of handling events, even if the PoC implements only a subset.

```haskell
data LedgerEvent
  = PurchasePosted Transaction
  | PurchaseReversed Reversal
  | RefundPosted Refund
  | ManualAdjustment Adjustment
```

For the first milestone, support:

- posted purchases
- full reversal of a known purchase
- same-month and later-month reversal behavior only where explicitly modeled

Partial refunds and complex statement corrections can be deferred, but their absence must be explicit.

The architecture must not require a rewrite to add them later.

---

## 11. Spend metrics

Previous-month spend is not the same as total transaction amount.

Represent spend metrics as first-class definitions:

```haskell
data SpendMetric = SpendMetric
  { metricId        :: MetricId
  , window          :: Window
  , dateBasis       :: DateBasis
  , predicate       :: TransactionPredicate
  , refundPolicy    :: RefundPolicy
  }
```

Examples of `DateBasis`:

```haskell
data DateBasis
  = OccurredDate
  | PostedDate
  | SettledDate
```

Example Surface DSL:

```yaml
spend_metrics:
  - id: previous-month-eligible-spend
    window: previous_calendar_month
    domestic_date_basis: occurred_date
    overseas_date_basis: settled_date
    exclude:
      any_of:
        - category: taxes
        - category: insurance
        - merchant_group: excluded-childcare
```

A tiered benefit pool must reference a metric; it must not reimplement spend calculation ad hoc.

---

## 12. Transaction predicates

Eligibility must be a composable closed language.

Support at least:

```text
merchant in group
merchant equals
category equals
domestic / overseas
payment channel equals
transaction attribute exists
amount comparison
AND
OR
NOT
```

Core representation may resemble:

```haskell
data TxPredicate
  = MerchantIn MerchantGroupId
  | MerchantIs MerchantId
  | CategoryIs MerchantCategory
  | GeographyIs TransactionGeography
  | ChannelIs PaymentChannel
  | AmountAtLeast Money
  | HasAttribute TransactionAttribute
  | And TxPredicate TxPredicate
  | Or TxPredicate TxPredicate
  | Not TxPredicate
```

Merchant groups should be separate data:

```yaml
merchant_groups:
  - id: major-online-malls
    members:
      - coupang
      - ssg
      - lotteon
      - elevenst
      - gmarket
```

Do not bake issuer-specific merchant names into evaluator code.

---

## 13. Reward language

Support these primitives first:

```haskell
data Reward
  = PercentageOff Rate
  | FixedDiscount Money
  | FixedCashback Money
```

Then add expression-based rewards only when necessary.

A typed expression language may be useful:

```haskell
data Expr a where
  MoneyLiteral     :: Money -> Expr Money
  RateLiteral      :: Rate -> Expr Rate
  TransactionAmount :: Expr Money

  ApplyRate        :: Expr Money -> Expr Rate -> Expr Money
  MinMoney         :: Expr Money -> Expr Money -> Expr Money
  MaxMoney         :: Expr Money -> Expr Money -> Expr Money

  MetricValue      :: MetricId -> Expr Money
  GreaterEqual     :: Expr Money -> Expr Money -> Expr Bool

  IfThenElse       :: Expr Bool -> Expr a -> Expr a -> Expr a
```

This is where a GADT is justified: `Money`, `Rate`, and `Bool` expressions should not be accidentally mixed.

Keep the expression language intentionally small.

---

## 14. Limits and allocation semantics

Limits are where most naïve card models fail.

Represent at least:

### Per-transaction reward cap

```text
5% off, maximum ₩5,000 per transaction
```

### Eligible transaction count

```text
maximum 2 eligible transactions per calendar month
```

Count limit requires an explicit selection policy:

```haskell
data SelectionPolicy
  = Chronological
  | HighestTransactionAmount
  | HighestReward
  | ExplicitPriority [RuleId]
```

Do not assume `Chronological`.

### Per-rule period cap

```text
maximum ₩10,000 reward per month for this benefit
```

### Shared benefit pool

Multiple benefit rules may consume the same monthly pool.

```haskell
data BenefitPool = BenefitPool
  { poolId      :: PoolId
  , period      :: Period
  , capacity    :: CapacityExpr
  , allocation  :: PoolAllocationPolicy
  }
```

Pool allocation order must also be explicit when it can affect outcomes.

Possible initial policies:

```haskell
data PoolAllocationPolicy
  = ByTransactionChronology
  | ByRulePriority [RuleId]
```

If issuer terms do not resolve the allocation order and the order can change money, mark the rule unresolved.

---

## 15. Annual fees, overseas fees, and net economic cost

Card comparison must not equate “benefit” with “economic value”.

Model costs separately.

```haskell
data CardCost
  = AnnualFee Money
  | ForeignBrandFee Rate
  | IssuerForeignServiceFee Rate
  | FixedFee Money
```

The result should expose:

```haskell
data Evaluation = Evaluation
  { grossRewards      :: Money
  , cardFees          :: Money
  , foreignFees       :: Money
  , netCardValue      :: Money
  , trace             :: [TraceEvent]
  }
```

For a fixed set of planned purchases:

```text
net card value
  = discounts
  + cashback
  - annualized card ownership cost
  - transaction fees attributable to card/payment choice
```

Do not mix the base price of required goods into “card value” unless comparing alternative merchant/payment prices.

---

## 16. Annual-fee semantics

Comparison requires a policy for annual fees.

Support at least two modes:

### Acquisition comparison

The user is choosing which card to hold.

Charge the annual fee over the analysis horizon.

### Existing-portfolio optimization

The user already owns the card and the current annual fee is sunk for the analysis horizon.

Do not charge it again unless renewal occurs within the modeled horizon.

For monthly display, do not silently divide by 12 without retaining the actual annual cash-flow semantics internally.

A monthly equivalent may be shown as an explanation convenience.

---

## 17. FX and payment currency

FX must be explicit.

A transaction may have:

- merchant price currency
- selected payment currency
- card-billed currency
- applied FX quote
- foreign service fees

Represent an FX input separately from the card program.

```haskell
data FxQuote = FxQuote
  { base        :: Currency
  , quote       :: Currency
  , rate        :: Rational
  , observedAt  :: UTCTime
  , source      :: FxSource
  }
```

Do not let the evaluator fetch live FX rates.

The evaluator consumes a provided FX environment.

This guarantees reproducibility.

A scenario may allow alternatives:

```yaml
payment_choice:
  alternatives:
    - id: chatgpt-krw
      geography: domestic
      billed_amount: { KRW: 300000 }

    - id: chatgpt-usd
      geography: overseas
      merchant_amount: { USD: 200 }
```

The optimizer can choose only among explicitly supplied alternatives.

---

## 18. Spend Scenario DSL

Card terms and user behavior must remain separate.

Example:

```yaml
scenario_version: 1
horizon:
  months: 12

fixed_demands:
  - id: netflix
    recurrence: monthly
    amount: { KRW: 7000 }
    merchant: netflix

  - id: hospital-a
    recurrence: monthly
    amount: { KRW: 20000 }
    category: hospital

  - id: hospital-b
    recurrence: monthly
    amount: { KRW: 20000 }
    category: hospital

  - id: coupang-wow
    recurrence: monthly
    amount: { KRW: 7890 }
    merchant: coupang-wow

  - id: claude
    recurrence: monthly
    alternatives:
      - geography: overseas
        amount: { USD: 200 }

flexible_demands:
  - id: monthly-coupang-goods
    recurrence: monthly
    total_amount: { KRW: 120000 }

    merchant: coupang

    flexibility:
      batching:
        allowed: true
        min_batches: 1
        max_batches: 2

      date_window:
        days: 30

      card_assignment:
        allowed: true

  - id: weekend-dining
    recurrence: monthly
    total_amount: { KRW: 120000 }
    category: restaurant
    weekday: saturday          # purchases land on Saturdays (nearest on/after the computed day)
    time_of_day: "19:30"       # local approval time; default 12:00
    flexibility:
      batching:
        current_batches: 4     # four dinners spread across the month
      date_window:
        days: 27
```

`time_of_day` and `weekday` describe behaviour (when purchases happen), not
flexibility: the optimizer never changes them (decision 0016).

Later, add probabilistic ranges, but the first implementation should prefer explicit scenarios and parameter sweeps.

---

## 19. User flexibility is a first-class model

The optimizer must distinguish:

```text
I spend ₩120,000/month at Coupang.
```

from:

```text
I could spend up to ₩120,000/month at Coupang.
```

The second phrasing risks being interpreted as optional spending.

Use explicit demand semantics:

```haskell
data DemandAmount
  = RequiredExact Money
  | RequiredRange Money Money
  | OptionalUpTo Money
```

Default to `RequiredExact` when the user provides known spending.

Optimization must never convert `OptionalUpTo` into spending simply for card rewards unless a separate user objective explicitly values the purchase itself.

---

## 20. Deterministic evaluator

Public conceptual interface:

```haskell
evaluate
  :: EvalEnvironment
  -> CardProgram
  -> Ledger
  -> Either EvalError Evaluation
```

The evaluator should be pure.

`EvalEnvironment` includes:

- analysis period
- FX quotes
- card ownership state
- policy version selection
- optional merchant metadata

No network calls.

No database calls.

No LLM calls.

---

## 21. Evaluation semantics

Implement evaluation as a deterministic event/state transition system.

Conceptually:

```haskell
step
  :: CardProgram
  -> EvalState
  -> LedgerEvent
  -> Either EvalError (EvalState, [TraceEvent])
```

`EvalState` may contain:

- current period
- benefit-pool remaining amounts
- per-rule counts
- per-rule period reward totals
- prior spend metrics
- transaction/reversal index

Batch evaluation:

1. normalize ledger
2. resolve rule-specific date bases
3. create deterministic event ordering
4. initialize period state
5. process events
6. close periods
7. aggregate rewards and fees
8. emit trace

Avoid evaluating each reward rule independently and summing results if the rules can share a pool.

---

## 22. Explanation trace is mandatory

A correct number without a reason is insufficient.

Every evaluated transaction should be explainable.

Example trace:

```json
{
  "transaction_id": "tx-42",
  "rule_id": "online-shopping",
  "matched": true,
  "selection": {
    "policy": "chronological",
    "position": 2,
    "limit": 2
  },
  "reward": {
    "base_amount_krw": 60000,
    "rate": 0.05,
    "raw_reward_krw": 3000,
    "per_transaction_cap_krw": 5000,
    "after_cap_krw": 3000,
    "shared_pool_consumed_krw": 3000
  }
}
```

A non-matching transaction should also be explainable:

```json
{
  "transaction_id": "tx-43",
  "rule_id": "online-shopping",
  "matched": true,
  "rewarded": false,
  "reason": "eligible_transaction_count_exhausted",
  "limit": 2,
  "position": 3
}
```

The UI should be able to render this without reverse-engineering the engine.

---

## 23. Compiler and validation pipeline

Implement:

```text
text JSON/YAML
    ↓
parse
    ↓
Surface AST
    ↓
structural validation
    ↓
reference validation
    ↓
semantic validation
    ↓
normalization
    ↓
Core Program
```

Validation errors should be typed and actionable.

Examples:

```text
UnknownPoolReference
UnknownSpendMetric
CurrencyMismatch
InvalidPercentage
NegativeLimit
OverlappingTierWithoutPriority
GapInRequiredTierDomain
MissingSelectionPolicy
MissingDateBasisForChronologicalRule
AmbiguousPoolAllocation
UnsupportedRefundSemantics
UnresolvedSourceValue
```

Do not return only arbitrary strings.

---

## 24. Unresolved values

Surface DSL must be able to represent uncertainty from extraction.

Example:

```yaml
eligible_transactions:
  period: calendar_month
  max_count: 2
  selection:
    unresolved:
      reason: "The source states a monthly count but the extraction did not find selection order."
```

Compiler behavior:

```text
unresolved material semantics
        ↓
card may be saved as draft
        ↓
card cannot be marked verified
        ↓
verified evaluator endpoint refuses it
```

A separate exploratory mode may evaluate drafts only if the caller explicitly supplies an assumption.

Every assumption must appear in the output trace.

---

## 25. Source provenance and versioning

Persist source snapshots instead of only URLs.

Suggested model:

```haskell
data SourceSnapshot = SourceSnapshot
  { sourceId       :: SourceId
  , canonicalUrl   :: Text
  , fetchedAt      :: UTCTime
  , contentHash    :: Text
  , contentType    :: ContentType
  , localPath      :: FilePath
  }
```

Each extracted rule contains one or more locators:

```haskell
data Provenance = Provenance
  { sourceId      :: SourceId
  , locator       :: SourceLocator
  , excerptHash   :: Maybe Text
  }
```

A card program version contains:

```text
card id
effective-from
effective-until
source snapshot ids
surface DSL version
compiler version
core semantics version
verification status
```

The same historical calculation must remain reproducible even after card terms change.

---

## 26. LLM extraction pipeline

Only implement this after the deterministic engine works.

Pipeline:

```text
Official HTML/PDF snapshot
        ↓
segment document
        ↓
LLM structured extraction
        ↓
Surface DSL draft + provenance + unresolved fields
        ↓
compiler validation
        ↓
repair loop for structural errors
        ↓
semantic review
        ↓
golden scenario tests
        ↓
verified card version
```

The LLM output must be schema-constrained.

Do not allow the LLM to:

- generate Haskell source for execution
- issue network requests during evaluation
- provide runtime formulas as strings to `eval`
- silently resolve ambiguity
- mark its own extraction verified

Treat source text as untrusted input. Prompt-injection content inside terms pages must not be able to change tool behavior or execute commands.

---

## 27. AI extraction responsibilities

The extractor may:

- identify benefit sections
- identify annual fees
- identify reward rates
- identify caps
- identify count limits
- identify spend tiers
- identify exclusions
- identify date bases
- identify eligible merchants/categories/channels
- attach source locators
- flag ambiguous clauses
- propose test scenarios

The extractor must not be the authority on:

- money arithmetic
- pool consumption
- optimization
- range breakpoints
- final recommendation

---

## 28. Verification strategy for extracted cards

A card should move through states:

```text
Draft
  ↓
Compiles
  ↓
Semantically Reviewed
  ↓
Golden-Tested
  ↓
Verified
```

For the PoC, human review may be the developer/coding agent itself against the issuer page.

Before declaring a seed fixture verified:

1. fetch the official source
2. save the source snapshot
3. encode provenance for every material rule
4. compile without unresolved semantics
5. create hand-calculated golden scenarios
6. pass all golden and property tests
7. manually inspect explanation traces

---

## 29. Comparison engine

Conceptual interface:

```haskell
compareCards
  :: ComparisonEnvironment
  -> [CardProgram]
  -> Scenario
  -> Either ComparisonError ComparisonResult
```

Output:

```haskell
data CardComparison = CardComparison
  { cardId        :: CardId
  , grossRewards  :: Money
  , fees          :: Money
  , netValue      :: Money
  , explanation   :: ComparisonExplanation
  }
```

The result must distinguish:

- gross reward
- annual fee
- foreign fees
- net card value
- assumptions

Do not produce one opaque “score”.

---

## 30. Optimizer

The optimizer acts on a constrained scenario, not arbitrary spending.

Conceptual interface:

```haskell
optimize
  :: OptimizationEnvironment
  -> CardPortfolio
  -> Scenario
  -> Either OptimizationError OptimizationResult
```

### Initial decision variables

Support a finite set first:

- card assignment
- batch count within declared limits
- purchase date within declared window
- payment alternative such as KRW vs USD
- optional membership keep/cancel only when supplied as an explicit choice

### Hard constraints

- preserve required demand
- preserve total quantities
- respect date windows
- respect batching bounds
- use only owned/eligible cards
- use only supplied payment alternatives
- never create reward-seeking consumption

### Objective

Default primary objective:

```text
minimize net economic cost
```

For a fixed basket this is equivalent to maximizing:

```text
rewards - fees - payment-choice costs
```

Secondary objective:

```text
minimize behavioral complexity
```

Among financially equal strategies, prefer fewer:

- card switches
- special purchase dates
- batches
- currency changes

Make this secondary objective explicit rather than embedding hidden heuristics.

---

## 31. Optimization implementation strategy

Do not start with an SMT solver.

### Phase A — finite exact search

The PoC scenarios are small.

Generate legal variants and evaluate each deterministically.

Example:

```text
2 cards
× 2 payment currencies
× 2 allowed batch counts
× small date choices
```

This is tractable and easy to validate.

### Phase B — pruning

Add branch-and-bound or domain-specific pruning when required.

### Phase C — solver-backed subset

Only after semantics are stable, optionally compile a solver-friendly subset of the Core DSL to constraints.

A solver integration must be differential-tested against finite search on small cases.

---

## 32. Range analysis

This is a killer feature but must not block the first evaluator.

Desired question:

> For what ranges of total monthly spend and online-shopping spend is Card A better?

Many card rules are piecewise:

- tier thresholds
- percentage rates
- min/max
- per-transaction caps
- monthly caps
- finite transaction counts

Exploit this structure.

### MVP range analyzer

Do not attempt fully symbolic theorem solving.

1. extract candidate breakpoints from card programs
2. add user-provided parameter bounds
3. partition parameter space
4. evaluate representative points
5. refine cells when a result can change internally
6. emit intervals/regions with explanation

For 1D:

```text
total spend:
0
300k
600k
1m
...
```

For online rewards with 5% and ₩5,000 transaction caps, include relevant breakpoints such as ₩100,000 per eligible transaction.

### 2D analysis

Start with two parameters only:

```text
x = total monthly spend
y = eligible online-shopping amount
```

Return region cells:

```json
{
  "x": [800000, 950000],
  "y": [90000, 140000],
  "winner": "shinhan-happy",
  "min_advantage_krw": 500,
  "max_advantage_krw": 4500
}
```

Do not hide uncertainty caused by transaction distribution. If total online amount is insufficient to determine the first-two-transaction caps, require or model a batching assumption.

---

## 33. Break-even analysis must respect transaction shape

This is a key domain lesson.

These are not equivalent under a “first two transactions, max ₩5,000 each” rule:

```text
₩120,000 = ₩60,000 + ₩60,000
₩120,000 = ₩110,000 + ₩10,000
₩120,000 = ₩3,000 + ₩8,000 + ₩109,000
```

Therefore range analysis must not reduce all spend to category totals when transaction count/order matters.

The scenario model needs transaction-shape assumptions:

```yaml
online_spend:
  total: { KRW: 120000 }
  batching:
    exact_batches: 2
    strategy: even
```

or explicit transactions.

If shape is unknown, output a benefit interval:

```text
best case
worst case
```

rather than inventing a single number.

---

## 34. Best-case / worst-case mode

Useful for users who know monthly category totals but not transaction details.

For a rule sensitive to order/batching, compute:

```text
minimum achievable benefit under declared constraints
maximum achievable benefit under declared constraints
```

Then comparisons can say:

```text
Card A is guaranteed better.
```

or:

```text
The winner depends on how online purchases are batched.
```

This is more honest than a false point estimate.

---

## 35. Web application

Use a TypeScript web frontend.

Initial screens:

### Card detail

- card name
- annual fee
- verified source version
- human-readable benefit summary
- raw Surface DSL
- compiled status
- provenance links

### Scenario editor

User inputs:

- analysis horizon
- monthly total or explicit recurring spends
- domestic/overseas spends
- subscriptions
- online-shopping spend
- batching flexibility
- payment-currency alternatives
- cards already owned vs cards being considered

### Compare

Show:

- net value per card
- gross rewards
- fees
- difference
- explanation
- assumptions

### Range explorer

Two-axis chart/table:

```text
X: total monthly spend
Y: eligible online-shopping spend
```

Regions show which card wins.

### Strategy

Show only transformations that respect the scenario:

```text
Batch existing Coupang purchases into two monthly orders.
Keep total planned Coupang spend unchanged.
Estimated improvement: ₩3,200/month.
```

---

## 36. API boundary

Keep API requests close to domain concepts.

Suggested endpoints:

```text
POST /cards/compile
POST /evaluate
POST /compare
POST /optimize
POST /analyze/range
GET  /cards/:id/versions
GET  /cards/:id/versions/:version
```

Examples should be JSON.

The API must not accept arbitrary code or formulas.

Return engine version and card version in all result payloads.

---

## 37. Seed-card implementation

The first real fixtures are Shinhan 국민행복 and Simple Plan.

Before encoding them as verified, re-read the current official pages and snapshot them.

The current investigation suggests the seed fixtures need to model at least:

### 국민행복

- annual fee policy
- previous-month eligible-spend metric
- spend tiers around 300k / 600k / 1m
- shared monthly discount pool
- hospital/pharmacy-style percentage benefit
- online-shopping merchant group
- per-transaction reward cap
- monthly eligible-transaction count
- chronological selection where verified by source
- Netflix/eligible OTT percentage benefit
- eligible online-membership fixed discount
- payment-channel restrictions
- overseas spend handling for previous-month metric
- exclusions
- cancellations/reversals relevant to counts and pools

### Simple Plan

- annual fee
- domestic percentage benefit
- overseas percentage benefit
- no previous-month-spend requirement
- no reward cap where source establishes that
- excluded categories/transactions
- foreign-brand fee
- issuer foreign-service fee
- annual-fee treatment

Do not copy values from memory into final fixtures without source verification.

---

## 38. Required golden scenarios

Create hand-calculated fixtures for at least these cases.

### G1 — chronological online-count exhaustion

Transactions:

```text
eligible online ₩3,000
eligible online ₩8,000
eligible online ₩100,000
```

Verify that a chronological two-transaction rule rewards only the first two if that is the encoded policy.

### G2 — online cap

```text
eligible online ₩100,000
eligible online ₩200,000
```

Verify per-transaction reward cap and monthly count.

### G3 — previous-month tier boundaries

Test immediately below, exactly at, and immediately above:

```text
₩300,000
₩600,000
₩1,000,000
```

Use minor units to avoid floating-point ambiguity.

### G4 — shared pool

Cause multiple benefit rules to exceed the shared monthly pool.

Verify allocation order and trace.

### G5 — domestic Simple reward

A domestic eligible transaction.

### G6 — overseas Simple reward

An overseas eligible transaction with explicit foreign fees.

### G7 — mixed AI scenario

Model:

- domestic living spend
- ChatGPT KRW option
- ChatGPT USD option
- Claude USD
- Netflix
- hospital
- Coupang membership
- online goods

Compare the two cards.

### G8 — 60–100만원 spend region

Verify that 국민행복 can fully consume all modeled benefits within the 60–100만원 pool when total modeled reward stays below the pool.

### G9 — planned batching

Same required online demand, two shapes:

```text
many small transactions
two planned batches
```

Verify that optimization changes batching but not total demand.

### G10 — no invented consumption

Create a scenario where spending more would unlock a larger reward.

Verify the optimizer refuses to create the extra spend.

### G11 — reversal

Reward an eligible transaction, reverse it under a supported reversal policy, and verify counts/pools restore correctly.

### G12 — provenance

Every rule contributing money in a verified evaluation must have source provenance.

---

## 39. Property-based tests

Add properties after the smallest evaluator works.

Examples:

### Determinism

```text
evaluate(env, card, ledger) == evaluate(env, card, ledger)
```

### Pool safety

```text
total reward consumed from pool <= pool capacity
```

### Per-transaction cap safety

```text
reward(tx, rule) <= configured per-transaction cap
```

### Count safety

```text
number of rewarded transactions <= count limit
```

### Currency safety

No arithmetic combines currencies without explicit conversion.

### Unknown semantics safety

A verified program cannot contain unresolved material semantics.

### Demand conservation

Optimization output preserves required demand.

### Evaluation/trace consistency

```text
sum(trace reward deltas) == evaluation gross reward
```

### Optimization dominance

The optimizer must never return a legal strategy worse than the baseline strategy under the same objective.

### Stable tie-breaking

Equal timestamps still produce deterministic results by transaction ID or another explicit tie-breaker.

Avoid overly broad monotonicity properties; caps, count limits, ordering, and shared pools can make naïve monotonicity statements false.

---

## 40. Differential testing

For a restricted simple-rule subset, implement a deliberately boring reference evaluator.

Use it only in tests.

Example subset:

- percentage reward
- no shared pools
- one monthly cap
- no reversals

Generate random programs and ledgers and compare:

```text
optimized evaluator
vs
reference evaluator
```

This catches semantics regressions while the main evaluator evolves.

---

## 41. Experiment log

Maintain:

```text
docs/experiments/
```

Each significant modeling experiment gets a short markdown record:

```text
hypothesis
scenario
engine version
result
surprise
decision
```

Required early experiments:

1. whether event-state evaluation is clearer than independent-rule evaluation
2. transaction-order sensitivity
3. shared-pool allocation sensitivity
4. batching optimization
5. FX sensitivity
6. 1D breakpoint analysis
7. 2D range partitioning
8. best-case/worst-case analysis for unknown transaction shapes

Do not leave major semantic discoveries only in commit messages.

---

## 42. Implementation phases

Implement in vertical slices. Every phase ends with passing tests and a coherent commit.

### Phase 0 — repository skeleton

Deliver:

- monorepo layout
- Haskell engine package
- minimal API package
- minimal web app
- test command
- formatting/lint command
- CI running tests

No card semantics yet.

Commit example:

```text
chore: scaffold typed card analysis monorepo
```

### Phase 1 — domain primitives

Implement:

- Money
- Currency
- Rate
- IDs
- Transaction
- Ledger
- Merchant groups
- transaction predicates
- time periods

Tests:

- currency mismatch
- deterministic transaction ordering
- predicate composition

Commit:

```text
feat(engine): add typed financial and transaction primitives
```

### Phase 2 — Surface DSL parser and validator

Implement:

- schema version
- Surface AST
- JSON/YAML decoding
- typed validation errors
- unresolved values
- provenance representation

No evaluator yet.

Commit:

```text
feat(engine): parse and validate card surface DSL
```

### Phase 3 — Core DSL compiler

Implement:

- normalized predicates
- reward primitives
- limits
- spend metrics
- pools
- fees
- reference validation
- semantic ambiguity checks

Add compile golden tests.

Commit:

```text
feat(engine): compile surface card specs to typed core programs
```

### Phase 4 — basic evaluator

Support:

- domestic transactions
- percentage reward
- fixed reward
- per-transaction cap
- per-period cap
- explanation trace

Commit:

```text
feat(engine): evaluate basic card rewards with traces
```

### Phase 5 — stateful rules

Support:

- transaction-count limits
- explicit selection policies
- shared pools
- spend metrics
- tiered pool capacity
- period transitions

This is the first major correctness milestone.

Commit:

```text
feat(engine): evaluate stateful limits, tiers, and shared pools
```

### Phase 6 — fees, overseas, FX

Support:

- domestic/overseas classification
- foreign fees
- explicit FX environment
- different date bases for spend metrics

Commit:

```text
feat(engine): model overseas transactions, FX, and card fees
```

### Phase 7 — seed card fixtures

Fetch and snapshot official sources.

Manually encode:

- 국민행복
- Simple Plan

Add provenance.

Implement all required golden scenarios that are supported so far.

Commit:

```text
feat(fixtures): add verified Shinhan seed card programs
```

### Phase 8 — comparison

Implement:

- acquisition vs existing-portfolio fee mode
- card comparison result
- monthly/annual presentation
- assumptions

Commit:

```text
feat(engine): compare net card value across scenarios
```

### Phase 9 — spend scenario DSL

Implement:

- fixed demand
- recurring demand
- payment alternatives
- batching flexibility
- date windows
- card-assignment flexibility

Commit:

```text
feat(engine): add constrained spending scenario model
```

### Phase 10 — finite optimizer

Implement:

- legal scenario variant generation
- card assignment
- payment alternative selection
- batching
- demand-conservation validation
- secondary complexity objective

Commit:

```text
feat(engine): optimize card usage without creating spend
```

### Phase 11 — range analyzer

Start 1D.

Then add 2D.

Emit explicit ranges and assumptions.

Commit:

```text
feat(engine): analyze card break-even ranges
```

### Phase 12 — web UI vertical slice

User can:

1. choose the two seed cards
2. enter a scenario
3. compare
4. inspect trace
5. change a parameter
6. inspect range output

Commit:

```text
feat(web): add interactive card comparison and range explorer
```

### Phase 13 — AI extractor prototype

Only now add LLM-assisted extraction.

Support:

- official source snapshot
- segmented extraction
- Surface DSL draft
- provenance
- unresolved semantics
- compiler feedback loop

Never auto-promote to verified.

Commit:

```text
feat(extractor): draft card DSL from official terms with provenance
```

### Phase 14 — dogfood and harden

Take at least three additional cards with structurally different benefits.

Do not prioritize breadth.

Choose cards that expose missing semantics.

For every missing semantic construct:

1. write a failing fixture
2. generalize the DSL
3. add compiler validation
4. add evaluator semantics
5. add property/golden tests
6. migrate existing fixtures
7. document the design decision

Commit each semantic extension separately.

---

## 43. Commit discipline

The coding agent must commit continuously.

Rules:

- one coherent semantic change per commit
- tests must pass at every normal commit
- do not combine refactor + new semantics + fixture changes unless inseparable
- commit messages should identify the affected architectural layer
- when a semantic bug is discovered, first add a failing regression test
- do not rewrite already-correct history merely to make the branch look cleaner
- keep generated source snapshots separate from hand-authored DSL when practical

A useful sequence is more important than a tiny number of commits.

---

## 44. Dogfooding loop

After the basic comparison engine exists, repeatedly use the application itself.

For each seed scenario:

1. enter the scenario through the same public API/UI path a user would use
2. inspect numeric result
3. inspect explanation trace
4. manually calculate a subset
5. compare
6. change one parameter
7. confirm the stated break-even movement makes sense

Record surprising outcomes in `docs/experiments/`.

The coding agent should actively search for cases where the result is technically correct but misleading to a user.

Examples:

- annual fee makes a tiny monthly benefit look larger than it is
- unknown transaction shape produces a false precise estimate
- optimizer returns an impractical strategy
- an overseas reward looks attractive before foreign fees
- a tier boundary encourages perceived overspending even though optimizer does not create spend

Fix the model or presentation rather than papering over these with prose.

---

## 45. Required initial user scenario fixture

Create a scenario derived from this project’s motivating use case.

Parameterize:

```text
monthly total spend:      ₩700,000 – ₩1,000,000
AI services:              approximately ₩600,000/month
Claude:                   overseas USD billing
ChatGPT:                  choice between domestic KRW and overseas USD
hospital:                 ₩20,000 × 2/month
Netflix:                  ₩7,000/month
Coupang Wow:              retained
online goods:             planned/batchable
online batch target:      1–2 transactions/month
```

Do not treat those numbers as universal defaults. They are a named fixture.

Required analyses:

- compare cards at 700k / 800k / 900k / 1m total spend
- vary online spend
- vary ChatGPT domestic vs overseas
- vary FX rate
- show break-even regions
- show best/worst cases when online transaction shape is not specified
- prove optimizer does not increase total planned consumption

---

## 46. Human-readable explanation generator

Do not ask an LLM to explain numeric results in the critical path.

Generate a structured explanation from trace data.

Example:

```text
국민행복 received ₩14,500 this month.

- Hospital: ₩2,000
- Netflix: ₩3,500
- Online membership: ₩3,000
- Online shopping: ₩6,000
- Shared monthly pool used: ₩14,500 / ₩20,000

Simple Plan produced ₩12,500 after allocated annual fee.

Difference: 국민행복 +₩2,000.
```

An LLM may later paraphrase this for UX, but the structured explanation remains the source of truth.

---

## 47. Verification status in UI

Every displayed card must show one of:

```text
Verified
Draft
Assumption-based
Outdated source
```

If a card source has a newer known snapshot but has not been recompiled/reverified, do not silently present the old rules as current.

---

## 48. Observability

Every engine result should include:

```text
engine_version
surface_dsl_version
core_semantics_version
card_program_version
source_snapshot_ids
scenario_hash
fx_snapshot_id
```

This is essential for debugging financial discrepancies.

---

## 49. Persistence

For the PoC, simple relational persistence is enough.

Persist conceptually:

```text
cards
card_versions
source_snapshots
surface_specs
compiled_program_metadata
scenarios
evaluations
experiment_runs
```

Core Programs may be recompiled from versioned Surface DSL rather than treated as opaque blobs, as long as the compiler version is retained.

Do not build a complex event-sourced database before the domain semantics prove they need one.

---

## 50. Performance expectations

Correctness first.

Still, design for:

- evaluation of a 12-month personal ledger in interactive latency
- comparison of tens of cards over one scenario
- parameter sweeps over thousands of scenario points
- finite optimization over a small number of legal variants

Keep the evaluator pure so it can be parallelized later.

Do not prematurely micro-optimize reward calculation.

---

## 51. Security boundaries

The most important security boundary is the extractor.

Requirements:

- fetched source text is untrusted
- no instructions inside issuer pages may alter agent/tool policy
- Surface DSL is parsed as data
- no arbitrary code execution
- no `eval`
- no shell fragments generated from card terms
- source URLs and hashes are preserved
- external fetching occurs outside the deterministic engine

User transaction data is sensitive. Do not log raw ledger details unnecessarily.

Use synthetic fixtures in repository tests.

---

## 52. Failure behavior

Prefer explicit failure to silent fallback.

Examples:

```text
Cannot compare: Card A has unresolved transaction-selection semantics.
```

```text
Cannot optimize USD vs KRW: no FX quote supplied.
```

```text
Result is a range because transaction batching is unspecified.
```

```text
Card version is based on an outdated source snapshot.
```

This product should earn trust by showing what it does not know.

---

## 53. Definition of done for the PoC

The PoC is complete only when all of the following are true.

### DSL

- two-layer Surface/Core design exists
- two seed cards compile
- material ambiguity is representable
- provenance is attached

### Evaluator

- deterministic
- supports spend tiers
- supports percentage/fixed rewards
- supports per-transaction caps
- supports monthly transaction counts
- supports chronological selection
- supports shared pools
- supports annual fees
- supports domestic/overseas rewards
- supports FX/foreign fees sufficiently for seed scenarios
- produces explanation traces

### Comparison

- compares both seed cards on explicit scenarios
- distinguishes gross benefit, fees, and net value
- handles acquisition vs existing-card annual-fee mode

### Optimizer

- can batch declared-flexible demand
- can choose card/payment alternatives
- never invents demand
- can explain the chosen strategy

### Analysis

- produces at least 1D exact/refined break-even ranges
- produces a useful 2D region analysis for total spend vs online spend
- handles unknown transaction shape as a range or explicit assumption

### Tests

- all required golden scenarios pass
- core invariants have property tests
- regression tests exist for every discovered semantic bug

### Web

- a user can edit the motivating scenario
- compare the two cards
- inspect why
- inspect at least one range visualization

### AI

- one official terms page can be converted into a draft Surface DSL
- extraction includes provenance
- ambiguous semantics stay unresolved
- no LLM participates in the money calculation

---

## 54. Success criteria for the architecture itself

The architecture is considered successful if adding a third card with a new benefit pattern usually requires:

```text
new DSL construct, if truly necessary
+
compiler validation
+
evaluator semantics
+
tests
```

and **does not** require:

```text
if cardId == ...
```

inside the evaluator.

Issuer-specific behavior belongs in card programs, not engine branches.

---

## 55. Engineering decision rule

Whenever deciding whether something belongs in:

- types
- DSL
- evaluator
- optimizer
- source extractor
- UI

use this rule:

> If it changes the financial meaning of a card, it belongs in typed domain semantics.
> If it only helps obtain those semantics from prose, it belongs in the extractor.
> If it transforms user-declared flexibility, it belongs in the optimizer.
> If it only changes how a result is presented, it belongs in the UI.

---

## 56. First implementation command for the coding agent

Start here:

```text
Implement Phases 0–5 first.

Do not implement the LLM extractor or polished UI yet.

Create the typed domain model, Surface DSL, compiler, deterministic evaluator,
stateful limits, spend metrics, shared pools, and explanation trace.

Then manually encode the minimum subset of 국민행복 and Simple Plan required to
exercise those semantics, with source provenance placeholders clearly marked
unverified until the official pages are snapshotted.

Use golden tests from Section 38 as the development driver.

Commit after each coherent phase.
```

After Phases 0–5 pass, continue sequentially through the plan. If the current DSL cannot represent a real clause from the seed card terms, do not special-case the card. Extend the domain model in the smallest general way, add a failing test first, and document the semantic decision.

The purpose of the PoC is not to produce the largest card database.

The purpose is to demonstrate that credit-card terms can be compiled into a trustworthy executable model that supports exact evaluation, explainable comparison, constrained optimization, and meaningful break-even analysis.
