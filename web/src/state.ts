import type { Assumption, CardRef, Scenario } from "./types";

const KEY = "card-benefits.scenario.v2";

export interface AppState {
  scenario: Scenario | null;
  cards: string[];
  /** Explicit assumptions per card id for cards with unresolved values. */
  assumptions: Record<string, Assumption[]>;
}

/** Card references for API calls: plain ids, or {card_id, assumptions} when assumptions exist. */
export function cardRefs(state: AppState, ids: string[]): CardRef[] {
  return ids.map((id) => {
    const as = state.assumptions[id];
    return as && as.length ? { card_id: id, assumptions: as } : id;
  });
}

export function loadState(): AppState {
  try {
    const raw = localStorage.getItem(KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<AppState>;
      return {
        scenario: parsed.scenario ?? null,
        cards: parsed.cards ?? [],
        assumptions: parsed.assumptions ?? {},
      };
    }
  } catch {
    /* ignore */
  }
  return { scenario: null, cards: [], assumptions: {} };
}

export function saveState(state: AppState): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(state));
  } catch {
    /* ignore */
  }
}
