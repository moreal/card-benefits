/** Fallback for `<Errored>` around engine-backed content. */
export function ErrorPanel(props: {
  error: unknown;
  title?: string;
  onRetry?: () => void;
}) {
  const message = () =>
    props.error instanceof Error ? props.error.message : String(props.error);
  return (
    <div class="card error-panel" role="alert">
      <h3>{props.title ?? "Something went wrong"}</h3>
      <pre class="error">{message()}</pre>
      <p class="muted">
        The engine reported the error above. If it is unreachable, start{" "}
        <code>card-api</code> on port 8080 (<code>cabal run card-api</code>).
        {props.onRetry && (
          <>
            {" "}
            <button onClick={() => props.onRetry?.()}>Retry</button>
          </>
        )}
      </p>
    </div>
  );
}
