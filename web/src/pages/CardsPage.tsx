import { For } from "solid-js";

import { Link } from "~/components/common/Link";
import { StatusBadge } from "~/components/common/StatusBadge";
import { useEngine } from "~/state/engine";

export function CardsPage() {
  const engine = useEngine();
  return (
    <>
      <h2>Cards</h2>
      <p class="muted">
        Every card shows its verification status. Only <em>Verified</em> cards
        are evaluated in verified mode.
      </p>
      <table>
        <thead>
          <tr>
            <th>Card</th>
            <th>Issuer</th>
            <th>Status</th>
            <th />
          </tr>
        </thead>
        <tbody>
          <For each={engine.cards()}>
            {(c) => (
              <tr>
                <td>
                  <Link href={`/cards/${encodeURIComponent(c.card_id)}`}>
                    {c.display_name}
                  </Link>
                </td>
                <td>{c.issuer ?? ""}</td>
                <td>
                  <StatusBadge
                    status={c.verification_status}
                    sourceStatus={c.source_status}
                    needsAssumptions={c.needs_assumptions}
                  />
                </td>
                <td class="muted">{c.card_id}</td>
              </tr>
            )}
          </For>
        </tbody>
      </table>
    </>
  );
}
