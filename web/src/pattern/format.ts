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

/** Korean particle for a name: picked by the final consonant of the last
 * Hangul syllable before any trailing parenthetical (which is not read
 * aloud: "배달앱 (배달의민족·요기요)" → 은) or punctuation; "이(가)" when there
 * is no Hangul to go by (e.g. "Air One"). */
export function josa(
  word: string,
  withFinal: string,
  withoutFinal: string,
): string {
  const base = word
    .replace(/\s*\([^()]*\)\s*$/, "")
    .replace(/[^\uac00-\ud7a3]+$/, "");
  const last = base.charCodeAt(base.length - 1);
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
  if (m)
    return `${itemLabelText}${josa(itemLabelText, "은", "는")} 월 ${m[1]}회 결제로 가정`;
  return note;
}
