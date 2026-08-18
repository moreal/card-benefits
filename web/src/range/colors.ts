import { moneyAmount } from "~/format";
import type { Interval } from "~/types";

const COLORS = ["#d97706", "#2563eb", "#059669", "#7c3aed", "#db2777"];

/** Stable colour per card position in a range result (ties/undecided use --tie). */
export function colorFor(cardId: string | null, cards: string[]): string {
  if (cardId === null) return "var(--tie)";
  const i = cards.indexOf(cardId);
  return COLORS[i % COLORS.length] ?? "#888";
}

export function intervalAt(
  intervals: Interval[],
  x: number,
): Interval | undefined {
  return intervals.find(
    (iv) => moneyAmount(iv.from) <= x && x < moneyAmount(iv.to),
  );
}
