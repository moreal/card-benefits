/**
 * App-wide state shared by the scenario / compare / range / strategy pages:
 * the working scenario, the cards being compared, and per-card assumptions.
 * Persisted to localStorage; provided through context from the root.
 */
import {
  type Accessor,
  createContext,
  createEffect,
  createMemo,
  createStore,
  deep,
  type ParentProps,
  type Store,
  type StoreSetter,
  untrack,
  useContext,
} from "solid-js";

import { api } from "~/api";
import type { Assumption, CardRef, Scenario } from "~/types";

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

export function loadAppState(): AppState {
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

export function saveAppState(state: AppState): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(state));
  } catch {
    /* ignore */
  }
}

export async function loadDefaultScenario(): Promise<Scenario> {
  const list = await api.scenarios();
  const first =
    list.find((s) => s.scenario_id === "motivating-ai-household") ?? list[0];
  if (!first) throw new Error("no scenario fixtures available");
  return api.scenario(first.scenario_id);
}

export interface AppStateContextValue {
  state: Store<AppState>;
  setState: StoreSetter<AppState>;
}

const AppStateContext = createContext<AppStateContextValue>();

export function AppStateProvider(props: ParentProps) {
  const [state, setState] = createStore<AppState>(loadAppState());
  // `deep` both copies and subscribes deeply, so any nested edit persists.
  createEffect(
    () => deep(state),
    (plain) => saveAppState(plain),
    { defer: true },
  );
  return (
    <AppStateContext value={{ state, setState }}>
      {props.children}
    </AppStateContext>
  );
}

export function useAppState(): AppStateContextValue {
  return useContext(AppStateContext);
}

/**
 * The working scenario, loading the default fixture into the store the first
 * time it is needed. Reads suspend (via `<Loading>`) until it is available.
 */
export function useScenario(): Accessor<Scenario> {
  const { state, setState } = useAppState();
  const loaded = createMemo(() => state.scenario ?? loadDefaultScenario());
  createEffect(
    () => loaded(),
    (s) => {
      if (untrack(() => state.scenario)) return;
      setState((d) => {
        d.scenario = s;
        if (!d.cards.length)
          d.cards = [...s.cards_owned, ...s.cards_considered];
      });
    },
  );
  return loaded;
}
