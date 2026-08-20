# 0018 — Benefit-level partial stacking: `exclusive_with`

Status: accepted (needed by KB YOU Wish up 카드)

## Context

Card-level `benefit_stacking` knows two modes: `stackable` (every matching
rule pays) and `exclusive_first_rewarded` (the first rewarding rule wins).
KB YOU Wish up sits between them: "KB Pay 10% 할인 … 음식/건강/여가/차량
할인서비스와 중복 적용 가능 (단, 통신/구독 할인은 중복 적용 불가)". A
restaurant purchase paid with KB Pay earns both discounts, but a telecom
autopay charged through KB Pay must earn only one. Neither existing mode can
express a *pairwise* exception.

## Decision

- A benefit may declare `exclusive_with: [<benefit-id>, …]` — the benefits it
  must not stack with on a single transaction. The compiler validates the
  references (`unknown_rule_reference`), rejects self-references
  (`exclusive_with_self`), and closes the relation symmetrically: if A lists
  B, both compiled rules carry the other's id.
- Semantics under `benefit_stacking: stackable`: when a rule matches and one
  of its exclusive partners has already rewarded this transaction, the rule
  is excluded with the existing `ExcludedByStacking <winner>` trace
  (`reason: already_rewarded_by_other_rule`). Declaration order therefore
  decides the winner, exactly as it already does for
  `exclusive_first_rewarded` — for KB YOU Wish up the 통신/구독 rules are
  declared before `kb-pay` so the area discount wins (docs/decisions/0020
  records that interpretation).
- Under `exclusive_first_rewarded` the construct would be dead configuration,
  so the compiler rejects it (`exclusive_with_without_stackable`), flagging
  only the rules that declared it.

## Consequences

The evaluator tracks the full list of rules that rewarded a transaction
(previously only the first). No new trace vocabulary: UI code that already
renders `already_rewarded_by_other_rule` needs no change. Existing programs
are unaffected (`exclusive_with` defaults to the empty list, and the JSON of
compiled rules gains an always-present `exclusive_with` array).
