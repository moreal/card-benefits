import "./style.css";
import { api } from "./api";
import { escapeHtml, formatVersion } from "./format-version";
import { cardRefs, loadState, saveState } from "./state";
import type { CardSummary, RuleTrace, Scenario } from "./types";
import { renderCardDetail, renderCardList } from "./views/cards";
import { renderComparison, renderTraceRows } from "./views/compare";
import { renderRange1D, renderRange2D, renderRangeForm } from "./views/range";
import { loadDefaultScenario, renderScenarioEditor } from "./views/scenario";
import { renderOptimization } from "./views/strategy";
import { mountPatternPage } from "./pattern-page";
import {
  setCards,
  setCurrentBatches,
  setDemandAmount,
  setFeeMode,
  setFxRate,
  setMonths,
} from "./scenario-edit";

const app = document.querySelector<HTMLElement>("#app")!;
const state = loadState();
let allCards: CardSummary[] = [];
let lastComparison: import("./types").ComparisonResult | null = null;

function shell(active: string, body: string, version: string): string {
  const link = (href: string, label: string, key: string) =>
    `<a href="${href}" class="${active === key ? "active" : ""}">${label}</a>`;
  return `<header><h1>Card Benefit Analysis</h1><nav>${link("#/pattern", "소비 패턴", "pattern")}${link("#/cards", "카드", "cards")}${link("#/scenario", "시나리오", "scenario")}${link("#/compare", "비교", "compare")}${link("#/range", "구간 탐색", "range")}${link("#/strategy", "전략", "strategy")}</nav><span class="version">${escapeHtml(version)}</span></header><main class="${active === "pattern" ? "wide" : ""}">${body}</main>`;
}

async function ensureScenario(): Promise<Scenario> {
  if (!state.scenario) {
    state.scenario = await loadDefaultScenario();
    if (!state.cards.length)
      state.cards = [
        ...state.scenario.cards_owned,
        ...state.scenario.cards_considered,
      ];
    saveState(state);
  }
  return state.scenario;
}

async function route(): Promise<void> {
  const hash = location.hash || "#/pattern";
  let version = "";
  try {
    version = formatVersion(await api.version());
  } catch {
    version = "engine unavailable — start card-api";
  }
  try {
    if (!allCards.length) allCards = await api.cards();
    if (hash === "#/pattern") {
      app.innerHTML = shell("pattern", "", version);
      await mountPatternPage(app.querySelector("main")!, state, allCards);
    } else if (hash.startsWith("#/cards/")) {
      app.innerHTML = shell(
        "cards",
        await renderCardDetail(
          decodeURIComponent(hash.slice("#/cards/".length)),
        ),
        version,
      );
    } else if (hash === "#/cards") {
      app.innerHTML = shell("cards", await renderCardList(), version);
    } else if (hash === "#/compare") {
      const s = await ensureScenario();
      app.innerHTML = shell(
        "compare",
        `<p class="muted">Comparing ${state.cards.length} card(s) on “${escapeHtml(s.id ?? "custom")}”… </p>`,
        version,
      );
      lastComparison = await api.compare(cardRefs(state, state.cards), s);
      app.innerHTML = shell(
        "compare",
        renderComparison(lastComparison),
        version,
      );
      bindTrace();
    } else if (hash === "#/range") {
      const s = await ensureScenario();
      app.innerHTML = shell(
        "range",
        renderRangeForm(s, { x: "living", y: "online-goods" }),
        version,
      );
      bindRange(s);
    } else if (hash === "#/strategy") {
      const s = await ensureScenario();
      app.innerHTML = shell(
        "strategy",
        `<p class="muted">Optimizing over owned cards ${escapeHtml(s.cards_owned.join(", "))}…</p>`,
        version,
      );
      const o = await api.optimize(cardRefs(state, s.cards_owned), s);
      app.innerHTML = shell("strategy", renderOptimization(o), version);
    } else if (hash === "#/scenario") {
      const s = await ensureScenario();
      app.innerHTML = shell(
        "scenario",
        renderScenarioEditor({ scenario: s, cardIds: state.cards, allCards }),
        version,
      );
      bindScenario();
    } else {
      location.hash = "#/pattern";
      return;
    }
  } catch (err) {
    app.innerHTML = shell(
      "",
      `<h2>Something went wrong</h2><pre class="error">${escapeHtml(err instanceof Error ? err.message : String(err))}</pre><p class="muted">Is <code>card-api</code> running on port 8080? Start it with <code>cabal run card-api</code>.</p>`,
      version,
    );
  }
}

function bindScenario(): void {
  const s0 = state.scenario!;
  const update = (s: Scenario) => {
    state.scenario = s;
    saveState(state);
  };
  app
    .querySelectorAll<HTMLInputElement>("[data-amount]")
    .forEach((el) =>
      el.addEventListener("change", () =>
        update(
          setDemandAmount(
            state.scenario!,
            el.dataset.amount!,
            Number(el.value),
          ),
        ),
      ),
    );
  app
    .querySelectorAll<HTMLInputElement>("[data-batches]")
    .forEach((el) =>
      el.addEventListener("change", () =>
        update(
          setCurrentBatches(
            state.scenario!,
            el.dataset.batches!,
            Number(el.value),
          ),
        ),
      ),
    );
  app
    .querySelector<HTMLInputElement>("[data-fx]")
    ?.addEventListener("change", (e) =>
      update(
        setFxRate(
          state.scenario!,
          Number((e.target as HTMLInputElement).value),
        ),
      ),
    );
  app
    .querySelector<HTMLSelectElement>("[data-fee-mode]")
    ?.addEventListener("change", (e) =>
      update(
        setFeeMode(state.scenario!, (e.target as HTMLSelectElement).value),
      ),
    );
  app
    .querySelector<HTMLInputElement>("[data-months]")
    ?.addEventListener("change", (e) =>
      update(
        setMonths(
          state.scenario!,
          Number((e.target as HTMLInputElement).value),
        ),
      ),
    );
  const readCards = () => {
    const compare = [...app.querySelectorAll<HTMLInputElement>("[data-card]")]
      .filter((c) => c.checked)
      .map((c) => c.dataset.card!);
    const owned = [...app.querySelectorAll<HTMLInputElement>("[data-owned]")]
      .filter((c) => c.checked)
      .map((c) => c.dataset.owned!);
    state.cards = compare;
    update(
      setCards(
        state.scenario!,
        owned,
        compare.filter((c) => !owned.includes(c)),
      ),
    );
  };
  app
    .querySelectorAll<HTMLInputElement>("[data-card],[data-owned]")
    .forEach((el) => el.addEventListener("change", readCards));
  app.querySelector("[data-action=compare]")?.addEventListener("click", () => {
    location.hash = "#/compare";
  });
  app.querySelector("[data-action=optimize]")?.addEventListener("click", () => {
    location.hash = "#/strategy";
  });
  app
    .querySelector("[data-action=reset]")
    ?.addEventListener("click", async () => {
      state.scenario = await loadDefaultScenario();
      state.cards = [
        ...state.scenario.cards_owned,
        ...state.scenario.cards_considered,
      ];
      saveState(state);
      void route();
    });
  void s0;
}

function bindAssumptions(id: string): void {
  const ta = app.querySelector<HTMLTextAreaElement>(
    `[data-assumptions="${CSS.escape(id)}"]`,
  );
  const status = app.querySelector<HTMLElement>("[data-assumptions-status]");
  app
    .querySelector("[data-action=save-assumptions]")
    ?.addEventListener("click", () => {
      if (!ta) return;
      try {
        const parsed = JSON.parse(ta.value) as {
          path: string;
          value: unknown;
          note?: string;
        }[];
        if (!Array.isArray(parsed))
          throw new Error("expected a JSON array of {path, value}");
        state.assumptions[id] = parsed;
        saveState(state);
        if (status)
          status.textContent = `saved ${parsed.length} assumption(s); they are sent with every request for this card`;
      } catch (err) {
        if (status)
          status.textContent = `invalid JSON: ${err instanceof Error ? err.message : String(err)}`;
      }
    });
}

function bindTrace(): void {
  if (!lastComparison) return;
  for (const c of lastComparison.cards) {
    const rules = c.evaluation.trace.filter(
      (e): e is RuleTrace => e.event === "rule_evaluated",
    );
    const month = app.querySelector<HTMLSelectElement>(
      `[data-trace-month="${CSS.escape(c.card_id)}"]`,
    );
    const all = app.querySelector<HTMLInputElement>(
      `[data-trace-all="${CSS.escape(c.card_id)}"]`,
    );
    const body = app.querySelector<HTMLElement>(
      `[data-trace-body="${CSS.escape(c.card_id)}"]`,
    );
    const rerender = () => {
      if (body && month)
        body.innerHTML = renderTraceRows(
          rules,
          month.value,
          all?.checked ?? false,
        );
    };
    month?.addEventListener("change", rerender);
    all?.addEventListener("change", rerender);
  }
}

function bindRange(s: Scenario): void {
  const defaults = JSON.parse(
    document.getElementById("range-defaults")?.textContent ?? "{}",
  ) as { x?: string; y?: string };
  const xSel = app.querySelector<HTMLSelectElement>("[data-range-x]");
  if (xSel && defaults.x) xSel.value = defaults.x;
  app
    .querySelector("[data-action=analyze]")
    ?.addEventListener("click", async () => {
      const out = document.getElementById("range-result")!;
      out.innerHTML = `<p class="muted">Analyzing…</p>`;
      const val = (sel: string) =>
        app.querySelector<HTMLInputElement>(sel)?.value ?? "";
      const x = {
        demand: val("[data-range-x]"),
        from: Number(val("[data-range-x-from]")),
        to: Number(val("[data-range-x-to]")),
      };
      const yDemand = val("[data-range-y]");
      const resolution = Number(val("[data-range-resolution]")) || 10000;
      const shape =
        (val("[data-range-shape]") as "current" | "best_worst") || "current";
      try {
        if (yDemand) {
          const y = {
            demand: yDemand,
            from: Number(val("[data-range-y-from]")),
            to: Number(val("[data-range-y-to]")),
          };
          out.innerHTML = renderRange2D(
            await api.range2D(state.cards, s, x, y, resolution),
          );
        } else {
          out.innerHTML = renderRange1D(
            await api.range1D(state.cards, s, x, resolution, shape),
          );
        }
      } catch (err) {
        out.innerHTML = `<pre class="error">${escapeHtml(err instanceof Error ? err.message : String(err))}</pre>`;
      }
    });
}

window.addEventListener("hashchange", () => void route());
void route();
