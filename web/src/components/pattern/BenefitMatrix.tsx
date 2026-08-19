import { For, Show } from "solid-js";

import {
  type CardResult,
  type MatrixRow,
  REASON_LABELS,
} from "~/pattern/analyze";
import { amountLabel, nativeLabel, won } from "~/pattern/format";
import { itemLabel, templateOf } from "~/pattern/model";
import { usePattern } from "~/state/pattern";

/** Item × card table: KRW value per month, native units, and engine reasons. */
export function BenefitMatrix(props: {
  cards: CardResult[];
  matrix: MatrixRow[];
  months: number;
}) {
  const ps = usePattern();
  const itemOf = (id: string) => ps.pattern.items.find((i) => i.id === id);
  return (
    <Show when={props.matrix.length > 0}>
      <div class="matrix">
        <h3>
          항목별로 얼마나 돌려받나{" "}
          <span class="muted">(월 평균, 원화 환산)</span>
        </h3>
        <p class="muted">
          각 칸은 그 항목의 결제에 실제로 붙은 혜택을 월 평균으로 합한 값입니다.
          포인트·마일은 카드에 선언된 값(또는 위의 가정)으로 환산했고, 노란
          표시는 규칙에는 해당했지만 보상이 0이 된 이유입니다.
        </p>
        <div class="table-wrap">
          <table class="matrix-table">
            <thead>
              <tr>
                <th>항목</th>
                <For each={props.cards}>
                  {(c) => (
                    <th>
                      <i class="swatch" style={{ background: c.color }} />
                      {c.short}
                    </th>
                  )}
                </For>
              </tr>
            </thead>
            <tbody>
              <For each={props.matrix}>
                {(row) => (
                  <Show when={itemOf(row.itemId)}>
                    {(item) => (
                      <tr>
                        <th class="item-th">
                          <div>{itemLabel(item(), ps.pattern.items)}</div>
                          <div class="muted">
                            월{" "}
                            {amountLabel(
                              templateOf(item()).currency,
                              item().amount,
                            )}{" "}
                            · {item().count}회
                          </div>
                        </th>
                        <For each={props.cards}>
                          {(c) => {
                            const cell = () => row.cells[c.cardId];
                            const native = () =>
                              Object.entries(cell()?.native ?? {})
                                .filter(([u]) => u !== "KRW")
                                .map(([u, n]) => nativeLabel(u, n))
                                .join(" + ");
                            return (
                              <Show
                                when={cell()}
                                fallback={<td class="num muted">—</td>}
                              >
                                {(cl) => (
                                  <td
                                    class={[
                                      "num",
                                      { best: row.bestCardId === c.cardId },
                                    ]}
                                  >
                                    <div class="cell-value">
                                      {cl().krwPerMonth > 0
                                        ? won(cl().krwPerMonth)
                                        : "—"}
                                    </div>
                                    <Show when={native()}>
                                      <div class="muted cell-native">
                                        {native()}
                                      </div>
                                    </Show>
                                    <div class="cell-meta">
                                      <Show
                                        when={
                                          cl().rewardedTx > 0 &&
                                          cl().rewardedTx < cl().totalTx
                                        }
                                      >
                                        <span class="muted">
                                          {cl().rewardedTx}/{cl().totalTx}건
                                        </span>
                                      </Show>
                                      <For each={Object.entries(cl().reasons)}>
                                        {([reason, n]) => (
                                          <span
                                            class="chip-reason"
                                            title={`${reason} × ${n}`}
                                          >
                                            {REASON_LABELS[reason] ?? reason}
                                          </span>
                                        )}
                                      </For>
                                    </div>
                                  </td>
                                )}
                              </Show>
                            );
                          }}
                        </For>
                      </tr>
                    )}
                  </Show>
                )}
              </For>
            </tbody>
            <tfoot>
              <tr>
                <th>월 혜택 합계</th>
                <For each={props.cards}>
                  {(c) => (
                    <td class="num">
                      {won(c.gross / Math.max(1, props.months))}
                    </td>
                  )}
                </For>
              </tr>
              <tr>
                <th>− 연회비·해외수수료 (월 환산)</th>
                <For each={props.cards}>
                  {(c) => (
                    <td class="num">
                      {won(
                        (c.cardFees + c.foreignFees) /
                          Math.max(1, props.months),
                      )}
                    </td>
                  )}
                </For>
              </tr>
              <tr class="total">
                <th>= 월 순가치 (순위 기준)</th>
                <For each={props.cards}>
                  {(c) => (
                    <td class="num">
                      <b>{won(c.monthly)}</b>
                    </td>
                  )}
                </For>
              </tr>
            </tfoot>
          </table>
        </div>
      </div>
    </Show>
  );
}
