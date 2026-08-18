import type { Scenario } from "./types";

const KEY = "card-benefits.scenario.v1";

export interface AppState {
  scenario: Scenario | null;
  cards: string[];
}

export function loadState(): AppState {
  try {
    const raw = localStorage.getItem(KEY);
    if (raw) return JSON.parse(raw) as AppState;
  } catch {
    /* ignore */
  }
  return { scenario: null, cards: [] };
}

export function saveState(state: AppState): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(state));
  } catch {
    /* ignore */
  }
}
