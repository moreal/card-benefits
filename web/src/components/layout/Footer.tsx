import { Errored, Loading } from "solid-js";

import { formatVersion } from "~/format-version";
import { useEngine } from "~/state/engine";

/** Engine provenance lives here, out of the consumer's first screen. */
export function Footer() {
  const engine = useEngine();
  return (
    <footer class="site-footer">
      <span>
        모든 금액은 카드 약관을 옮긴 규칙을 엔진이 계산한 값이며, 가정이 들어간
        카드는 표시됩니다.
      </span>
      <span class="version">
        <Errored fallback={<>engine unavailable — start card-api</>}>
          <Loading fallback={<>…</>}>{formatVersion(engine.version())}</Loading>
        </Errored>
      </span>
    </footer>
  );
}
