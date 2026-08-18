import { createEffect, createSignal, untrack } from "solid-js";

/**
 * A signal that follows `source` after it has been quiet for `ms`.
 * The initial value is taken synchronously; later changes are coalesced.
 * (Solid 2 effect: the compute phase tracks `source`, the apply phase owns
 * the timer and returns its cleanup, which cancels a superseded wait.)
 */
export function createDebounced<T>(source: () => T, ms: number): () => T {
  const [value, setValue] = createSignal<T>(
    // eslint-disable-next-line @typescript-eslint/no-unsafe-function-type
    untrack(source) as Exclude<T, Function>,
  );
  createEffect(
    source,
    (next) => {
      const id = window.setTimeout(() => setValue(() => next), ms);
      return () => window.clearTimeout(id);
    },
    { defer: true },
  );
  return value;
}
