/** Korean-facing number formatting for the usage-pattern page. */

export function won(n: number, opts: { sign?: boolean } = {}): string {
  const rounded = Math.round(n);
  const abs = Math.abs(rounded).toLocaleString("ko-KR");
  const sign = rounded < 0 ? "−" : opts.sign && rounded > 0 ? "+" : "";
  return `${sign}${abs}원`;
}

export function usd(n: number): string {
  return `$${n.toLocaleString("en-US", { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
}

export function amountLabel(currency: "KRW" | "USD", n: number): string {
  return currency === "USD" ? usd(n) : won(n);
}

/** "POINTS:kal-miles" → "마일", "POINTS:mysh" → "P", "KRW" → "원". */
export function unitLabel(unit: string): string {
  if (unit === "KRW") return "원";
  const id = unit.replace(/^POINTS:/, "");
  if (id === "kal-miles") return "마일";
  if (id === "mysh") return "P";
  return `${id}P`;
}

export function nativeLabel(unit: string, n: number): string {
  const rounded = Math.round(n);
  return `${rounded.toLocaleString("ko-KR")}${unitLabel(unit)}`;
}

export function pct(n: number): string {
  return `${Math.round(n * 100)}%`;
}

/** Korean subject particle for a name: 이/가 by the final consonant of a Hangul
 * name; "이(가)" when the last character is not Hangul (e.g. "Air One"). */
export function josa(
  word: string,
  withFinal: string,
  withoutFinal: string,
): string {
  const last = word.charCodeAt(word.length - 1);
  if (last >= 0xac00 && last <= 0xd7a3)
    return (last - 0xac00) % 28 === 0 ? withoutFinal : withFinal;
  return `${withFinal}(${withoutFinal})`;
}

/** Translate the engine's English shape note ("assumes X is paid in N
 * transaction(s) per month") for the Korean UI; other notes pass through. */
export function shapeNote(note: string, itemLabelText: string): string {
  const m = /^assumes .* is paid in (\d+) transaction\(s\) per month$/.exec(
    note,
  );
  if (m) return `${itemLabelText}은(는) 월 ${m[1]}회 결제로 가정`;
  return note;
}
