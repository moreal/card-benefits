# 0017 — Web app on SolidJS 2 (RC) with Yarn 4 / pnpm linker

Status: accepted (ARCHITECTURE.md §35, §42 Phase 12)

## Context

The web app started as a vanilla-TypeScript projection of the engine (HTML
strings + manual event binding, npm + `package-lock.json`). It grew a stateful
usage-pattern page and the imperative wiring became the main source of UI
bugs. The requested direction: Yarn with `nodeLinker: pnpm`, SolidJS 2 (release
candidate), and the front-end conventions of
[developers.portone.io](https://github.com/portone-io/developers.portone.io).

## Decision

Package manager

- `web/` is a Yarn 4 project (`packageManager: yarn@4.18.0`, resolved by
  corepack; nothing is vendored) with `.yarnrc.yml` `nodeLinker: pnpm`.
  `package-lock.json` is gone; `yarn.lock` is committed; `.yarn/*` is ignored
  except the conventional patches/plugins/releases/sdks/versions folders.
- Yarn's default 24-hour `npmMinimalAgeGate` is kept (supply-chain guard); it is
  why `@solidjs/vite-plugin` and `vitest` are pinned one release behind the
  freshest at the time of writing.
- `@solidjs/web@2.0.0-rc.0` imports `csstype` in its JSX types without declaring
  it; `packageExtensions` in `.yarnrc.yml` adds the dependency so the strict
  pnpm layout can resolve it.

Framework

- `solid-js@2.0.0-rc.0` + `@solidjs/web` (renderer, `jsxImportSource`),
  `@solidjs/router@2.0.0-next` with `hashHistory()` (URLs stay `#/pattern`),
  `@solidjs/vite-plugin@3` on Vite 8, Vitest 4 + jsdom +
  `@solidjs/testing-library` for component tests, TypeScript 6.
- Solid 2 idioms are followed as written in the package's `CHEATSHEET.md`:
  props are values (no accessor passing, no destructuring), two-argument
  `createEffect(compute, apply)`, `onSettled` for lifecycle, `createStore` with
  draft-first setters, class object/array form, `Loading`/`Errored` boundaries
  around async memos (`createMemo(() => api.compare(...))`), `isPending` for
  in-flight indicators, `deep(store)` (not `snapshot`) when a computation must
  track nested store changes.

Structure (portone-style)

- `src/pages/*` route components, `src/components/<area>/*` presentational
  pieces, `src/state/*` stores + contexts (`EngineProvider` for read-only engine
  data, `AppStateProvider` for the working scenario, `createPatternState` +
  `PatternContext` for the usage-pattern page), `~/*` path alias, 2-space
  `.editorconfig`, ESLint (typescript-eslint type-checked, eslint-plugin-solid,
  simple-import-sort, prettier compat) + Prettier as the style authority.
- Pure modules (`api`, `types`, `format`, `scenario-edit`, `pattern/*`,
  `range/colors`) are unchanged and keep their unit tests; the old string-render
  tests became component tests.

Design system (Emil Kowalski's design-engineering rules)

- `web/src/style.css` is token-first: a cool-grey numeric scale flipped for
  dark mode, alpha borders (`box-shadow: 0 0 0 1px`) instead of solid ones,
  hairline dividers on retina, radius/shadow/weight tokens, and motion tokens
  (strong `ease-out` for entrances, `ease-in-out` for on-screen movement,
  ≤320 ms). Only `transform`/`opacity` animate; every animation has a
  `prefers-reduced-motion` variant (opacity-only or none).
- Controls: 44 px hit areas on touch (`icon-btn::before`, `pointer: coarse`
  sizing), 16 px inputs on touch to avoid iOS zoom, labelled checkboxes drawn
  as pill "toggle chips", unit suffixes positioned over the field, styled
  range sliders with a filled track, `:focus-visible` rings, press feedback
  (`scale(0.97)`), hover only under `(hover: hover) and (pointer: fine)`,
  tabular numbers everywhere a value changes, no font-weight change on active
  states (nav uses a sliding underline).
- Results: sticky, translucent verdict card that follows the reader down the
  editor; ranking bars animate with `scaleX` (composite-only) and re-ranks
  glide through the View Transitions API (`::view-transition` keeps the page
  interactive; skipped under reduced motion or when unsupported); a skeleton
  holds the panel's shape on first load and a thin indeterminate line marks
  recomputation (`aria-live="polite"`); one-time entrances use
  `@starting-style`.

## Consequences

- `make test-web` / `make lint` call `yarn`; CI runs `corepack enable` then
  `yarn install --immutable`, `yarn lint`, `yarn test`, `yarn build`.
- The engine ↔ web contract is untouched: the same JSON endpoints, the same
  scenario projection, the same numbers (verified against the pre-migration
  results in experiment 0011).
- Solid 2 is a release candidate: `@solidjs/testing-library` declares a peer on
  `>=2.0.0` (warning only), and the eslint-plugin-solid rules are the 2.0-aware
  0.15 line. Revisit pins when 2.0.0 final ships.
