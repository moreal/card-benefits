import type {
  CardDetail,
  CardSummary,
  ComparisonResult,
  OptimizationResult,
  Range2DResult,
  RangeResult,
  Scenario,
  VersionInfo,
} from "./types";

const BASE = "/api";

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

export const api = {
  version: () => get<VersionInfo>("/version"),
  cards: () => get<{ cards: CardSummary[] }>("/cards").then((r) => r.cards),
  card: (id: string) => get<CardDetail>(`/cards/${encodeURIComponent(id)}`),
  scenarios: () =>
    get<{ scenarios: { scenario_id: string; description: string | null }[] }>(
      "/scenarios",
    ).then((r) => r.scenarios),
  scenario: (id: string) =>
    get<{ scenario: Scenario }>(`/scenarios/${encodeURIComponent(id)}`).then(
      (r) => r.scenario,
    ),
  compare: (
    cards: string[],
    scenario: Scenario,
    planOverrides: unknown[] = [],
  ) =>
    post<{ comparison: ComparisonResult }>("/compare", {
      cards,
      scenario,
      plan_overrides: planOverrides,
      mode: "verified",
    }).then((r) => r.comparison),
  optimize: (cards: string[], scenario: Scenario) =>
    post<{ optimization: OptimizationResult }>("/optimize", {
      cards,
      scenario,
    }).then((r) => r.optimization),
  range1D: (
    cards: string[],
    scenario: Scenario,
    x: { demand: string; from: number; to: number },
    resolution: number,
    shape: "current" | "best_worst",
  ) =>
    post<{ range: RangeResult }>("/analyze/range", {
      cards,
      scenario,
      x: { demand: x.demand, from: { KRW: x.from }, to: { KRW: x.to } },
      options: { resolution: { KRW: resolution }, shape, mode: "verified" },
    }).then((r) => r.range),
  range2D: (
    cards: string[],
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
      options: { resolution: { KRW: resolution }, mode: "verified" },
    }).then((r) => r.range),
};
