import { Repeat } from "solid-js";

/** Holds the results panel's shape while the first comparison is in flight. */
export function ResultsSkeleton() {
  return (
    <div class="skeleton" aria-busy="true" aria-label="계산 중">
      <div class="sk" style={{ height: "1.2rem", width: "40%" }} />
      <div class="sk" style={{ height: "5.5rem" }} />
      <Repeat count={5}>
        {() => <div class="sk" style={{ height: "3.4rem" }} />}
      </Repeat>
      <div class="sk" style={{ height: "14rem" }} />
    </div>
  );
}
