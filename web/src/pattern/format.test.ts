import { describe, expect, it } from "vitest";

import { josa, nativeLabel, shapeNote, unitLabel, won } from "./format";

describe("pattern formatting", () => {
  it("formats won with signs", () => {
    expect(won(141908)).toBe("141,908원");
    expect(won(-32232)).toBe("−32,232원");
    expect(won(42140, { sign: true })).toBe("+42,140원");
    expect(won(0, { sign: true })).toBe("0원");
  });
  it("labels reward units with or without the POINTS prefix", () => {
    expect(unitLabel("KRW")).toBe("원");
    expect(unitLabel("POINTS:kal-miles")).toBe("마일");
    expect(unitLabel("kal-miles")).toBe("마일");
    expect(unitLabel("mysh")).toBe("P");
    expect(nativeLabel("POINTS:mysh", 1234.6)).toBe("1,235P");
  });
  it("picks the subject particle by the final consonant", () => {
    expect(josa("국민행복", "이", "가")).toBe("이");
    expect(josa("Point Plan", "이", "가")).toBe("이(가)");
    expect(josa("온라인 쇼핑 (쿠팡·G마켓·11번가 등)", "은", "는")).toBe("은");
    expect(josa("배달앱 (배달의민족·요기요)", "은", "는")).toBe("은");
    expect(josa("기타 생활비 (일반 국내 결제)", "은", "는")).toBe("는");
    expect(josa("카드", "이", "가")).toBe("가");
  });
  it("translates the engine's shape note", () => {
    expect(
      shapeNote(
        "assumes online-shopping is paid in 6 transaction(s) per month",
        "온라인 쇼핑",
      ),
    ).toBe("온라인 쇼핑은 월 6회 결제로 가정");
    expect(
      shapeNote(
        "assumes living is paid in 8 transaction(s) per month",
        "기타 생활비 (일반 국내 결제)",
      ),
    ).toBe("기타 생활비 (일반 국내 결제)는 월 8회 결제로 가정");
    expect(shapeNote("other", "x")).toBe("other");
  });
});
