/**
 * Reactive state for the usage-pattern page: a persisted store of the
 * pattern, draft-first actions, and derived engine inputs. Everything money-
 * related still happens in the engine; this module only shapes requests.
 */
import {
  createContext,
  createEffect,
  createMemo,
  createSignal,
  createStore,
  deep,
  snapshot,
  type Store,
  useContext,
} from "solid-js";

import { PRESETS, type Toggle } from "~/pattern/catalog";
import {
  decodePatternParam,
  encodePatternParam,
  newItem,
  normalizePattern,
  type Pattern,
  patternCardRefs,
  patternFromPreset,
  type PatternSettings,
  toScenario,
} from "~/pattern/model";
import type { CardRef, Scenario } from "~/types";

const KEY = "card-benefits.pattern.v1";

/** Pattern carried in a share link (#/pattern?p=…), if the URL has one. */
function patternFromUrl(): Pattern | null {
  try {
    const hash = window.location.hash;
    const q = hash.indexOf("?");
    if (q === -1) return null;
    const params = new URLSearchParams(hash.slice(q + 1));
    const raw = params.get("p");
    if (!raw) return null;
    const p = decodePatternParam(raw);
    if (!p) return null;
    // consume the link: subsequent edits are this device's own state again
    params.delete("p");
    const rest = params.toString();
    const cleaned = hash.slice(0, q) + (rest ? `?${rest}` : "");
    window.history.replaceState(null, "", cleaned || "#/pattern");
    return p;
  } catch {
    return null;
  }
}

export function loadPattern(): Pattern {
  const shared = patternFromUrl();
  if (shared) return shared;
  try {
    const raw = localStorage.getItem(KEY);
    if (raw) return normalizePattern(JSON.parse(raw));
  } catch {
    /* ignore */
  }
  return normalizePattern(null);
}

/** The share URL for the current pattern. */
export function shareUrl(p: Pattern): string {
  const base = window.location.href.split("#")[0];
  return `${base}#/pattern?p=${encodePatternParam(p)}`;
}

export function savePattern(p: Pattern): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(p));
  } catch {
    /* ignore */
  }
}

export interface ReplacedPattern extends Pattern {
  sourcePresetId: string | null;
  reason: "preset" | "clear";
}

export interface PatternState {
  pattern: Store<Pattern>;
  /** Engine inputs derived from the pattern (deep-tracked). */
  scenario: () => Scenario;
  cardRefs: () => CardRef[];
  setAmount: (id: string, amount: number) => void;
  setCount: (id: string, count: number) => void;
  setToggle: (id: string, toggle: Toggle, on: boolean) => void;
  setEnabled: (id: string, enabled: boolean) => void;
  addItem: (kind: string) => void;
  removeItem: (id: string) => void;
  loadPreset: (presetId: string) => void;
  clear: () => void;
  updateSettings: (patch: Partial<PatternSettings>) => void;
  /** The preset the current pattern started from (null after a fresh load with edits). */
  sourcePresetId: () => string | null;
  /** Bumps on whole-pattern replacements (preset load, clear, undo). */
  generation: () => number;
  /** True once the user has edited the loaded preset. */
  modified: () => boolean;
  /** A user-modified pattern that a preset/clear just replaced, until dismissed. */
  replaced: () => ReplacedPattern | null;
  undoReplace: () => void;
  dismissReplaced: () => void;
}

/** Creates the page's pattern store; call inside a component (needs an owner). */
export function createPatternState(
  initial: Pattern = loadPattern(),
): PatternState {
  const [pattern, setPattern] = createStore<Pattern>(initial);
  createEffect(
    () => deep(pattern),
    (plain) => savePattern(plain),
    { defer: true },
  );
  const scenario = createMemo(() => toScenario(deep(pattern)));
  const cardRefs = createMemo(() => patternCardRefs(deep(pattern)));

  const item = (p: Pattern, id: string) => p.items.find((i) => i.id === id);
  const [sourcePresetId, setSourcePresetId] = createSignal<string | null>(
    initial.presetId,
  );
  const [generation, setGeneration] = createSignal(0);
  const [replaced, setReplaced] = createSignal<ReplacedPattern | null>(null);
  /** Keep the user's work recoverable when a whole-pattern replacement lands on it. */
  const stash = (reason: ReplacedPattern["reason"] = "preset") => {
    if (pattern.presetId === null && pattern.items.length > 0)
      setReplaced({
        ...snapshot(pattern),
        sourcePresetId: sourcePresetId(),
        reason,
      });
    else setReplaced(null);
  };

  return {
    pattern,
    scenario,
    cardRefs,
    sourcePresetId,
    generation,
    modified: () => pattern.presetId === null,
    replaced,
    undoReplace() {
      const prev = replaced();
      if (!prev) return;
      const { sourcePresetId: source, reason: _reason, ...restored } = prev;
      setReplaced(null);
      setSourcePresetId(source);
      setGeneration((g) => g + 1);
      setPattern(() => restored);
    },
    dismissReplaced() {
      setReplaced(null);
    },
    setAmount(id, amount) {
      setPattern((p) => {
        const it = item(p, id);
        if (!it) return;
        it.amount = Math.max(0, amount);
        p.presetId = null;
      });
    },
    setCount(id, count) {
      setPattern((p) => {
        const it = item(p, id);
        if (!it) return;
        it.count = Math.min(31, Math.max(1, Math.floor(count)));
        p.presetId = null;
      });
    },
    setToggle(id, toggle, on) {
      setPattern((p) => {
        const it = item(p, id);
        if (!it) return;
        it.toggles[toggle] = on;
        // SOL페이/KB Pay are both payment channels: only one can be on.
        if (on && toggle === "solpay") it.toggles.kbpay = false;
        if (on && toggle === "kbpay") it.toggles.solpay = false;
        p.presetId = null;
      });
    },
    setEnabled(id, enabled) {
      setPattern((p) => {
        const it = item(p, id);
        if (!it) return;
        it.enabled = enabled;
        p.presetId = null;
      });
    },
    addItem(kind) {
      setPattern((p) => {
        p.items.push(newItem(kind, p.items));
        p.presetId = null;
      });
    },
    removeItem(id) {
      setPattern((p) => {
        const idx = p.items.findIndex((i) => i.id === id);
        if (idx >= 0) p.items.splice(idx, 1);
        p.presetId = null;
      });
    },
    loadPreset(presetId) {
      const preset = PRESETS.find((x) => x.id === presetId);
      if (!preset) return;
      stash();
      // The user's own assumptions (mile value, quote, cards, start month)
      // survive a preset switch; presets only set what they declare.
      const base = snapshot(pattern.settings);
      setSourcePresetId(preset.id);
      setGeneration((g) => g + 1);
      setPattern(() => patternFromPreset(preset, base));
    },
    clear() {
      stash("clear");
      const settings = snapshot(pattern.settings);
      setSourcePresetId(null);
      setGeneration((g) => g + 1);
      setPattern(() => ({ version: 1, presetId: null, items: [], settings }));
    },
    updateSettings(patch) {
      setPattern((p) => {
        Object.assign(p.settings, patch);
      });
    },
  };
}

export const PatternContext = createContext<PatternState>();

export function usePattern(): PatternState {
  return useContext(PatternContext);
}
