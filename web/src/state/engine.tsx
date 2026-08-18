/**
 * Read-only engine data shared across pages: engine version, card catalog,
 * and per-card details (fetched once per session). Values are async memos;
 * readers wrap them in `<Loading>` / `<Errored>` boundaries.
 */
import {
  type Accessor,
  createContext,
  createMemo,
  getOwner,
  type ParentProps,
  runWithOwner,
  useContext,
} from "solid-js";

import { api } from "~/api";
import type { CardDetail, CardSummary, VersionInfo } from "~/types";

export interface EngineContextValue {
  version: Accessor<VersionInfo>;
  cards: Accessor<CardSummary[]>;
  /** Detail accessor for a catalog card, created lazily and cached. */
  cardDetail: (id: string) => Accessor<CardDetail>;
}

const EngineContext = createContext<EngineContextValue>();

export function EngineProvider(props: ParentProps) {
  const owner = getOwner();
  const version = createMemo(() => api.version());
  const cards = createMemo(() => api.cards());
  const details = new Map<string, Accessor<CardDetail>>();
  const cardDetail = (id: string): Accessor<CardDetail> => {
    let acc = details.get(id);
    if (!acc) {
      // Own the memo at the provider so it outlives the page that first asked.
      acc = runWithOwner(owner, () => {
        const detail = createMemo(() => api.card(id));
        return detail;
      });
      details.set(id, acc);
    }
    return acc;
  };
  return (
    <EngineContext value={{ version, cards, cardDetail }}>
      {props.children}
    </EngineContext>
  );
}

export function useEngine(): EngineContextValue {
  return useContext(EngineContext);
}
