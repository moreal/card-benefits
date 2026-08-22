import type {
  CardDetail,
  CardRef,
  CardSummary,
  CardVersionSummary,
  ComparisonResult,
  OptimizationResult,
  PortfolioResult,
  Range2DResult,
  RangeResult,
  Scenario,
  VersionInfo,
} from "./types";

// Local dev/preview proxies `/api` to the Haskell server (vite.config.ts).
// A static deployment (e.g. GitHub Pages) has no proxy, so it must be built
// with VITE_API_BASE_URL pointing at the deployed card-api's origin.
const BASE = import.meta.env.VITE_API_BASE_URL ?? "/api";

async function get<T>(path: string): Promise<T> {
  const res = await fetch(`${BASE}${path}`);
  if (!res.ok) throw new Error(`${path}: HTTP ${res.status}`);
  return (await res.json()) as T;
}

async function post<T>(path: string, body: unknown): Promise<T> {
  const res = await fetch(`${BASE}${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const json = (await res.json()) as T & {
    status?: string;
    error?: unknown;
    errors?: unknown;
  };
  if (!res.ok) {
    throw new Error(
      `${path}: ${JSON.stringify(json.error ?? json.errors ?? json)}`,
    );
  }
  return json;
}

// Requests use "exploratory" mode so that assumption-based cards (e.g. a mile
// valuation the user supplied) can be analysed; every result still carries each
// card's verification status and the assumptions that were applied.
export const api = {
  version: () => get<VersionInfo>("/version"),
  cards: () => get<{ cards: CardSummary[] }>("/cards").then((r) => r.cards),
  card: (id: string) => get<CardDetail>(`/cards/${encodeURIComponent(id)}`),
  cardVersions: (id: string) =>
    get<{ versions: CardVersionSummary[] }>(
      `/cards/${encodeURIComponent(id)}/versions`,
    ).then((r) => r.versions),
  scenarios: () =>
    get<{ scenarios: { scenario_id: string; description: string | null }[] }>(
      "/scenarios",
    ).then((r) => r.scenarios),
  scenario: (id: string) =>
    get<{ scenario: Scenario }>(`/scenarios/${encodeURIComponent(id)}`).then(
      (r) => r.scenario,
    ),
  compare: (
    cards: CardRef[],
    scenario: Scenario,
    planOverrides: unknown[] = [],
  ) =>
    post<{ comparison: ComparisonResult }>("/compare", {
      cards,
      scenario,
      plan_overrides: planOverrides,
      mode: "exploratory",
    }).then((r) => r.comparison),
  portfolio: (cards: CardRef[], scenario: Scenario) =>
    post<{ portfolio: PortfolioResult }>("/portfolio", {
      cards,
      scenario,
      mode: "exploratory",
    }).then((r) => r.portfolio),
  optimize: (cards: CardRef[], scenario: Scenario) =>
    post<{ optimization: OptimizationResult }>("/optimize", {
      cards,
      scenario,
      verified_only: false,
    }).then((r) => r.optimization),
  range1D: (
    cards: CardRef[],
    scenario: Scenario,
    x: { demand: string; from: number; to: number },
    resolution: number,
    shape: "current" | "best_worst",
  ) =>
    post<{ range: RangeResult }>("/analyze/range", {
      cards,
      scenario,
      x: { demand: x.demand, from: { KRW: x.from }, to: { KRW: x.to } },
      options: { resolution: { KRW: resolution }, shape, mode: "exploratory" },
    }).then((r) => r.range),
  range2D: (
    cards: CardRef[],
    scenario: Scenario,
    x: { demand: string; from: number; to: number },
    y: { demand: string; from: number; to: number },
    resolution: number,
  ) =>
    post<{ range: Range2DResult }>("/analyze/range", {
      cards,
      scenario,
      x: { demand: x.demand, from: { KRW: x.from }, to: { KRW: x.to } },
      y: { demand: y.demand, from: { KRW: y.from }, to: { KRW: y.to } },
      options: { resolution: { KRW: resolution }, mode: "exploratory" },
    }).then((r) => r.range),
};
