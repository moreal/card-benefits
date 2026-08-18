# 0002 — Compiler defaults and engine conventions

Status: accepted (Phase 3), extended by later records

Every default listed here is engine behaviour that a card program can override;
none of them is inferred from a source document. They are documented so that
"the compiler defaulted it" is never confused with "the source said it".

| Construct | Default | Override |
| --- | --- | --- |
| Billing currency | `KRW` | `card.billing_currency` |
| Issuer time zone (period bucketing) | `+09:00` | `card.timezone` |
| Benefit-rule date basis (period bucketing / ordering) | `occurred_date`, flagged as *not explicit* | `card.date_basis` |
| Benefit stacking | `stackable` | `card.benefit_stacking` |
| Reward rounding | `round_down` (원 단위 절사) | `benefits[].reward.rounding` |
| Reversal handling (same / later period) | *unspecified* → such reversals are refused at evaluation | `card.reversal_policy` |
| Metric refund policy | *unspecified* → cross-period reversals refused | `spend_metrics[].refund_policy` |
| Metric date basis for `unknown` geography | the domestic basis | — |
| Rate-based fee scope | overseas transactions | `fees[].applies_to` |
| Pool allocation with a single consumer | `by_transaction_chronology` (cannot change money) | `benefit_pools[].allocation` |

Hard rules (never defaulted):

- a transaction-count limit requires an explicit `selection` policy
  (`missing_selection_policy`), and `chronological` requires the card's date
  basis to be stated by the source or an assumption
  (`missing_date_basis_for_chronological_rule`);
- a pool consumed by more than one rule requires an explicit allocation policy
  (`ambiguous_pool_allocation`); a `by_rule_priority` list must cover every
  consumer;
- tiers must be non-empty, ascending, contiguous, and open-ended; the domain
  below the first tier yields zero capacity (this *is* documented engine
  behaviour: "no minimum spend reached → no limit");
- all money inside a program must be in the billing currency
  (`currency_mismatch`); percentages lie in [0, 1]; limits are non-negative;
  counts are positive.
