/**
 * Catalog for the usage-pattern editor: spend-item templates (what a household
 * buys, expressed in the ledger vocabulary the card programs match on),
 * example patterns seeded from the golden fixtures, and per-card presentation
 * metadata. Nothing here computes money — the engine does that.
 */
import type { Assumption } from "../types";

/** Behaviour toggles a template may offer. Each maps onto ledger facts. */
export type Toggle =
  "night" | "weekend" | "autopay" | "solpay" | "kbpay" | "usd" | "immediate";

export const TOGGLE_LABELS: Record<Toggle, { label: string; title: string }> = {
  night: {
    label: "21시 이후 결제",
    title: "승인 시각을 22:00로 둡니다 (Mr.Life Night 할인 21:00–09:00)",
  },
  weekend: {
    label: "주말",
    title: "각 결제를 가장 가까운 토요일로 옮깁니다 (주말 할인/적립 규칙)",
  },
  autopay: {
    label: "자동납부",
    title:
      "정기결제 자동납부 속성을 붙입니다 (Point Plan·KB 이동통신 자동납부)",
  },
  solpay: {
    label: "SOL페이",
    title:
      "결제 채널을 신한 SOL페이로 둡니다 (Point Plan 추가 적립·주말 배달앱) — KB Pay와 동시 선택 불가",
  },
  kbpay: {
    label: "KB Pay",
    title:
      "결제 채널을 KB Pay로 둡니다 (Wish up·My WE:SH KB Pay 10% 할인; My WE:SH는 모든 영역 할인과 중복, Wish up은 통신·구독 할인과 중복 불가) — SOL페이와 동시 선택 불가",
  },
  usd: {
    label: "해외(USD) 결제",
    title:
      "국내 PG 원화 결제 대신 해외 USD 결제 대안을 기본으로 씁니다 (해외 수수료·해외 혜택 적용)",
  },
  immediate: {
    label: "즉시결제",
    title:
      "이번 달 안에 즉시결제(선결제)한 일시불로 둡니다 (처음 소비관리 보너스 0.3% 적립)",
  },
};

export interface ItemTemplate {
  kind: string;
  group: string;
  label: string;
  /** Which card rules this item touches — shown as a hint, not used in math. */
  hint: string;
  merchant: string;
  category?: string;
  channel?: string;
  attributes?: string[];
  geography?: "domestic" | "overseas";
  currency: "KRW" | "USD";
  toggles: Toggle[];
  defaultAmount: number;
  defaultCount: number;
  step: number;
  max: number;
  dayOfMonth: number;
  /** Default approval time when the night toggle is off. */
  timeOfDay?: string;
}

const KRW_STEP = 5000;

export const TEMPLATES: ItemTemplate[] = [
  // ── 생활 ────────────────────────────────────────────────────────────
  {
    kind: "living",
    group: "생활",
    label: "기타 생활비 (일반 국내 결제)",
    hint: "Simple Plan 1% · ZERO Ed3 0.8%/1.2% M포인트 · ZERO Up 0.8% (무실적·무한도) · SOL트래블 0.5%P · Point Plan 건당 0.5~3% · 처음 즉시결제 0.3% (토글) · 모든 카드의 전월 실적에 반영",
    merchant: "general-living",
    category: "general",
    currency: "KRW",
    toggles: ["immediate"],
    defaultAmount: 400000,
    defaultCount: 10,
    step: 10000,
    max: 3000000,
    dayOfMonth: 2,
  },
  {
    kind: "convenience",
    group: "생활",
    label: "편의점",
    hint: "Mr.Life TIME 10% (일 1회·월 5회) · KB 편의점 10% (Wish up·My WE:SH, KB Pay와 중복) · 처음 오늘도 5% · Z work 10% (전월 50만↑) · K-패스 5% (KB Pay 추가 5%)",
    merchant: "cu",
    category: "convenience_store",
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 60000,
    defaultCount: 12,
    step: KRW_STEP,
    max: 400000,
    dayOfMonth: 1,
  },
  {
    kind: "mart",
    group: "생활",
    label: "대형마트 (이마트·홈플러스·롯데마트)",
    hint: "Mr.Life 주말 10% (일 1회, 건당 최대 5천원 — 주말 토글) · Hi-Point 잘 가는 곳 1~5% (이마트·홈플러스·롯데마트) · ZERO Up 1.6% (이마트·롯데마트·하나로마트, 건당 10만↑)",
    merchant: "emart",
    category: "grocery",
    currency: "KRW",
    toggles: ["weekend"],
    defaultAmount: 200000,
    defaultCount: 4,
    step: KRW_STEP,
    max: 1000000,
    dayOfMonth: 1,
  },
  {
    kind: "laundry",
    group: "생활",
    label: "세탁소",
    hint: "Mr.Life TIME 10% (일 1회·월 5회, 건당 최대 1천원)",
    merchant: "laundry-shop",
    category: "laundry",
    currency: "KRW",
    toggles: [],
    defaultAmount: 30000,
    defaultCount: 2,
    step: KRW_STEP,
    max: 200000,
    dayOfMonth: 9,
  },
  // ── 쇼핑 ────────────────────────────────────────────────────────────
  {
    kind: "online-shopping",
    group: "쇼핑",
    label: "온라인 쇼핑 (쿠팡·G마켓·11번가 등)",
    hint: "국민행복 온라인몰 5% (월 2회) · Mr.Life Night 10% (21시 이후) · 처음 오늘도 5% (쿠팡·컬리) · Z work 10% · KB Pay 결제 시 KB Pay 10% (쿠팡은 KB 온라인쇼핑 5% 대상이 아님)",
    merchant: "coupang",
    currency: "KRW",
    toggles: ["night", "kbpay", "immediate"],
    defaultAmount: 150000,
    defaultCount: 4,
    step: KRW_STEP,
    max: 1500000,
    dayOfMonth: 3,
  },
  {
    kind: "bookstore",
    group: "쇼핑",
    label: "인터넷서점 (YES24·알라딘·교보문고)",
    hint: "국민행복 교육 10% (월 2회, 건당 최대 5천원) · Z work 도서 10% (교보·YES24)",
    merchant: "yes24",
    currency: "KRW",
    toggles: [],
    defaultAmount: 30000,
    defaultCount: 1,
    step: KRW_STEP,
    max: 300000,
    dayOfMonth: 15,
  },
  {
    kind: "fashion",
    group: "쇼핑",
    label: "패션 온라인몰 (무신사·지그재그·29CM)",
    hint: "KB 온라인쇼핑 5% (KB Pay 결제 시에만) + KB Pay 10% 중복 — KB Pay 토글을 켜야 적용 · 처음 일상 5% (공식몰 직접결제, 건당 최대 2,500P)",
    merchant: "musinsa",
    currency: "KRW",
    toggles: ["night", "kbpay"],
    defaultAmount: 100000,
    defaultCount: 2,
    step: KRW_STEP,
    max: 1000000,
    dayOfMonth: 11,
  },
  // ── 외식·배달 ─────────────────────────────────────────────────────
  {
    kind: "dining",
    group: "외식·배달",
    label: "외식 (음식점)",
    hint: "KB 음식점 10% (Wish up·My WE:SH, KB Pay 10%와 중복 가능) · 처음 오늘도 5% (건당 500P·일 1천P) · Point Plan 주말 외식 1천P · Mr.Life Night 10% (21시 이후) · SOL트래블 주말 +1.5%P",
    merchant: "restaurant",
    category: "restaurant",
    currency: "KRW",
    toggles: ["weekend", "night", "kbpay"],
    defaultAmount: 200000,
    defaultCount: 6,
    step: KRW_STEP,
    max: 1500000,
    dayOfMonth: 1,
    timeOfDay: "12:30",
  },
  {
    kind: "delivery",
    group: "외식·배달",
    label: "배달앱 (배달의민족·요기요)",
    hint: "국민행복 밀딜리버리 10% (앱 내 카드결제, 월 2회) · My WE:SH 배달 5% (먹는데 진심) · Point Plan 주말 배달앱 1천P (SOL페이) · SOL트래블 주중 배달앱 +1.5%P (앱 내 카드결제) — 처음 오늘도 5%는 배달앱 제외",
    merchant: "baemin",
    attributes: ["in_app_payment"],
    currency: "KRW",
    toggles: ["weekend", "solpay"],
    defaultAmount: 80000,
    defaultCount: 4,
    step: KRW_STEP,
    max: 600000,
    dayOfMonth: 2,
    timeOfDay: "19:00",
  },
  {
    kind: "coffee",
    group: "외식·배달",
    label: "커피전문점",
    hint: "KB Wish up 여가 5% (오프라인, KB Pay와 중복) · My WE:SH 커피 5% (먹는데 진심) · 처음 오늘도 5% · Z work 10% (스타벅스·투썸 등) · K-패스 생활서비스 5% (KB Pay 추가 5%)",
    merchant: "starbucks",
    category: "coffee_shop",
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 60000,
    defaultCount: 10,
    step: 1000,
    max: 400000,
    dayOfMonth: 1,
    timeOfDay: "08:40",
  },
  // ── 구독·고정비 ───────────────────────────────────────────────────
  {
    kind: "fastfood",
    group: "외식·배달",
    label: "패스트푸드",
    hint: "K-패스 생활서비스 5% (전월 30만↑, 월 5천 통합, KB Pay 추가 5%) — My WE:SH 음식점 할인에서는 패스트푸드 제외",
    merchant: "mcdonalds",
    category: "fast_food",
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 30000,
    defaultCount: 3,
    step: 1000,
    max: 300000,
    dayOfMonth: 11,
  },
  {
    kind: "movie",
    group: "외식·배달",
    label: "영화관 (CGV·롯데시네마)",
    hint: "K-패스 생활서비스 5% (월 5천 통합, KB Pay 추가 5%) — My WE:SH '노는데 진심' 영화 30%는 팩 미선택이라 미적용",
    merchant: "cgv",
    category: "cinema",
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 30000,
    defaultCount: 2,
    step: 1000,
    max: 200000,
    dayOfMonth: 21,
  },
  {
    kind: "ott",
    group: "구독·고정비",
    label: "OTT 구독 (넷플릭스·유튜브 프리미엄)",
    hint: "국민행복 OTT 50% (월 1회, 최대 5천원) · KB OTT 30% (Wish up·My WE:SH 공식 사이트 정기결제; My WE:SH는 이동통신과 통합 월 5천) · 처음 OTT 15%",
    merchant: "netflix",
    attributes: ["recurring"],
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 17000,
    defaultCount: 1,
    step: 1000,
    max: 60000,
    dayOfMonth: 5,
  },
  {
    kind: "membership",
    group: "구독·고정비",
    label: "온라인 멤버십 (쿠팡와우·네이버플러스)",
    hint: "국민행복 월회비 3천원 할인 (월 1회) · 처음 멤버십 20% (쿠팡와우·네이버플러스)",
    merchant: "coupang-wow",
    currency: "KRW",
    toggles: [],
    defaultAmount: 7890,
    defaultCount: 1,
    step: 1000,
    max: 30000,
    dayOfMonth: 6,
  },
  {
    kind: "ai-subscription",
    group: "구독·고정비",
    label: "AI 구독 (ChatGPT·Claude 등)",
    hint: "원화(국내 PG) 결제면 국내 혜택, 해외 USD 결제면 해외 혜택 + 해외 수수료 — 결제 통화에 따라 순위가 달라질 수 있음",
    merchant: "openai",
    attributes: ["recurring"],
    currency: "KRW",
    toggles: ["usd"],
    defaultAmount: 30000,
    defaultCount: 1,
    step: 1000,
    max: 600000,
    dayOfMonth: 4,
  },
  {
    kind: "telecom",
    group: "구독·고정비",
    label: "통신요금",
    hint: "Mr.Life 월납요금 10% · KB 이동통신 10% (Wish up·My WE:SH) · 처음 통신 10% (자동납부 월 1회) · Hi-Point 1~5% (자동이체, 결제금액 월 10만원까지·초과분 0.2~2%) · K-패스 5% (자동납부 건당 1만원↑) · Z family 10% · 굿데이 10% (월 이용금액 3만) · ZERO Up 1.6% (건당 10만↑) — SOL트래블 적립 제외",
    merchant: "skt",
    category: "telecom",
    currency: "KRW",
    toggles: ["autopay", "kbpay"],
    defaultAmount: 65000,
    defaultCount: 1,
    step: 1000,
    max: 300000,
    dayOfMonth: 25,
  },
  {
    kind: "electricity",
    group: "구독·고정비",
    label: "전기요금",
    hint: "Mr.Life 월납요금 10% · Point Plan 자동납부 2만원당 1천P — Air One·ZERO Ed3·SOL트래블 적립/할인에서는 제외",
    merchant: "kepco",
    category: "electricity",
    currency: "KRW",
    toggles: ["autopay"],
    defaultAmount: 40000,
    defaultCount: 1,
    step: 1000,
    max: 300000,
    dayOfMonth: 20,
  },
  {
    kind: "gas",
    group: "구독·고정비",
    label: "도시가스",
    hint: "Mr.Life 월납요금 10% · Z family 생활요금 10% (자동납부) · Point Plan 자동납부 2만원당 1천P — Air One·ZERO Ed3·SOL트래블 적립/할인·Z family 실적에서는 제외",
    merchant: "city-gas",
    category: "city_gas",
    currency: "KRW",
    toggles: ["autopay"],
    defaultAmount: 30000,
    defaultCount: 1,
    step: 1000,
    max: 300000,
    dayOfMonth: 22,
  },
  {
    kind: "aptfee",
    group: "구독·고정비",
    label: "아파트 관리비 (정기결제)",
    hint: "Z family 생활요금 10% (자동납부, 전월 50만↑) — 관리비는 대부분 카드의 전월 실적에서 제외되는 함정 항목",
    merchant: "apt-mgmt",
    category: "apartment_fees",
    currency: "KRW",
    toggles: ["autopay"],
    defaultAmount: 250000,
    defaultCount: 1,
    step: 10000,
    max: 1000000,
    dayOfMonth: 25,
  },
  // ── 의료·교육 ─────────────────────────────────────────────────────
  {
    kind: "hospital",
    group: "건강·교육",
    label: "병원",
    hint: "국민행복 5% (병원/약국 통합 월 2회) · Mr.Life TIME 10% · KB 건강 5% (실적 구간별 월 5천/1만) · Z family 병원·약국 10% (전월 50만↑, 1일 1회)",
    merchant: "seoul-clinic",
    category: "hospital",
    currency: "KRW",
    toggles: [],
    defaultAmount: 40000,
    defaultCount: 2,
    step: KRW_STEP,
    max: 500000,
    dayOfMonth: 6,
  },
  {
    kind: "pharmacy",
    group: "건강·교육",
    label: "약국",
    hint: "국민행복 5% · Mr.Life TIME 10% · KB 건강 5% · Z family 10% (1일 1회) · K-패스 생활서비스 5% — Simple Plan·Point Plan 적립에서는 제외",
    merchant: "pharmacy",
    category: "pharmacy",
    currency: "KRW",
    toggles: [],
    defaultAmount: 20000,
    defaultCount: 2,
    step: 1000,
    max: 300000,
    dayOfMonth: 7,
  },
  {
    kind: "academy",
    group: "건강·교육",
    label: "학원·교육",
    hint: "국민행복 교육 10% (월 2회, 건당 최대 5천원) · Z family 학원 10% (전월 50만↑, 1일 1회) · 굿데이 10% (월 이용금액 30만!) · Point Plan 실적 제외",
    merchant: "academy",
    category: "academy",
    currency: "KRW",
    toggles: [],
    defaultAmount: 300000,
    defaultCount: 1,
    step: 10000,
    max: 2000000,
    dayOfMonth: 5,
  },
  {
    kind: "sports",
    group: "건강·교육",
    label: "헬스장·스포츠센터",
    hint: "KB 건강 5% (병원·약국과 통합한도) · 굿데이 휘트니스 10% (학원과 통합 월 30만 이용금액) · SOL트래블 운동 +1.5%P (전월 국내 40만↑)",
    merchant: "fitness-center",
    category: "sports_center",
    currency: "KRW",
    toggles: [],
    defaultAmount: 90000,
    defaultCount: 1,
    step: KRW_STEP,
    max: 500000,
    dayOfMonth: 2,
  },
  // ── 교통 ────────────────────────────────────────────────────────────
  {
    kind: "transit",
    group: "교통",
    label: "대중교통 (버스·지하철)",
    hint: "K-패스 10% (전월 30만↑, 월 5천 — 정부 K-패스 환급 20~53%는 별도) · 굿데이 교통 10% (월 이용금액 5만) · Z work 출퇴근 10% (전월 50만↑) — My WE:SH·K-패스 전월 실적에서는 교통요금 제외",
    merchant: "seoul-metro",
    category: "public_transport",
    currency: "KRW",
    toggles: [],
    defaultAmount: 60000,
    defaultCount: 40,
    step: 5000,
    max: 300000,
    dayOfMonth: 1,
    timeOfDay: "08:30",
  },
  {
    kind: "fuel",
    group: "교통",
    label: "주유소 (S-OIL 기준)",
    hint: "굿데이 60원/ℓ 할인 (일 10만·월 20만/40만 이용금액, 기준유가 가정) · Hi-Point 60P/ℓ (주유사별 월 2회·20만원까지) · Z family 10% (전월 50만↑, 1일 1회) · ZERO Up 1.6% (건당 10만↑)",
    merchant: "s-oil",
    category: "fuel",
    currency: "KRW",
    toggles: [],
    defaultAmount: 70000,
    defaultCount: 2,
    step: KRW_STEP,
    max: 600000,
    dayOfMonth: 9,
  },
  {
    kind: "taxi",
    group: "교통",
    label: "택시",
    hint: "Mr.Life Night 10% (21시 이후) · 처음 일상 5% · Z work 10% · SOL트래블 카카오T +1.5%P (앱 내 카드결제) · Air One 기본적립 제외",
    merchant: "kakao-taxi",
    category: "taxi",
    currency: "KRW",
    toggles: ["night"],
    defaultAmount: 40000,
    defaultCount: 4,
    step: KRW_STEP,
    max: 400000,
    dayOfMonth: 4,
  },
  {
    kind: "rail",
    group: "교통",
    label: "기차 (KTX·SRT)",
    hint: "처음 일상 5% (KTX) · SOL트래블 교통 +1.5%P (전월 국내 40만↑) · Air One 기본적립 제외",
    merchant: "ktx",
    category: "rail",
    currency: "KRW",
    toggles: [],
    defaultAmount: 120000,
    defaultCount: 2,
    step: KRW_STEP,
    max: 1000000,
    dayOfMonth: 13,
  },
  {
    kind: "parking",
    group: "교통",
    label: "주차장·세차장",
    hint: "KB 차량 10% (월 1만 한도, KB Pay와 중복 가능)",
    merchant: "seoul-parking",
    category: "parking",
    currency: "KRW",
    toggles: ["kbpay"],
    defaultAmount: 40000,
    defaultCount: 4,
    step: 1000,
    max: 300000,
    dayOfMonth: 8,
  },
  // ── 해외·여행 ─────────────────────────────────────────────────────
  {
    kind: "overseas",
    group: "해외·여행",
    label: "해외 결제 (직구·여행·해외 구독, USD)",
    hint: "Simple Plan 2% · Air One +1마일/1천원 + 1%P · SOL트래블 0.5%P + 수수료 면제(전월 국내 40만↑) · 처음 해외 일시불 5% (건당 최대 2,500P) · 그 외 카드는 브랜드 1~1.4% + 해외서비스 0.18~0.25% 수수료",
    merchant: "overseas-merchant",
    geography: "overseas",
    currency: "USD",
    toggles: [],
    defaultAmount: 100,
    defaultCount: 2,
    step: 10,
    max: 3000,
    dayOfMonth: 3,
  },
  {
    kind: "airline",
    group: "해외·여행",
    label: "국내 항공권·면세점",
    hint: "Air One 추가 1천원당 1마일 (전월 실적 50만↑) · SOL트래블 항공 +1.5%P (공식 홈페이지 원화 결제)",
    merchant: "korean-air",
    category: "airline",
    currency: "KRW",
    toggles: [],
    defaultAmount: 300000,
    defaultCount: 1,
    step: 10000,
    max: 3000000,
    dayOfMonth: 12,
  },
  {
    kind: "dutyfree",
    group: "해외·여행",
    label: "면세점 (롯데·신라·신세계)",
    hint: "SOL트래블 면세점 +1.5%P (전월 국내 40만↑)",
    merchant: "shilla-dutyfree",
    category: "duty_free",
    currency: "KRW",
    toggles: [],
    defaultAmount: 200000,
    defaultCount: 1,
    step: 10000,
    max: 3000000,
    dayOfMonth: 14,
  },
];

export const TEMPLATE_BY_KIND: Record<string, ItemTemplate> =
  Object.fromEntries(TEMPLATES.map((t) => [t.kind, t]));

export const GROUPS = [...new Set(TEMPLATES.map((t) => t.group))];

/** One line of an example pattern. */
export interface PresetItem {
  kind: string;
  amount: number;
  count?: number;
  toggles?: Toggle[];
  /** Overrides the template's default day (used to mirror fixtures). */
  dayOfMonth?: number;
}

export interface Preset {
  id: string;
  name: string;
  description: string;
  /** Golden / fixture this example is taken from, if any. */
  source?: string;
  items: PresetItem[];
  months?: number;
  feeMode?: "acquisition" | "existing_portfolio";
}

export const PRESETS: Preset[] = [
  {
    id: "ai-household",
    name: "AI 구독 가구",
    description:
      "생활비 15만 · Claude $200(해외) · ChatGPT 30만(원화) · 병원 2회 · 넷플릭스 · 쿠팡와우 · 쿠팡 생필품 12만(4회). ChatGPT를 USD로 바꾸면 국민행복이 3위로 밀립니다.",
    source: "fixtures/scenarios/motivating-ai-household.yaml · 골든 G7",
    items: [
      { kind: "living", amount: 150000, count: 1, dayOfMonth: 10 },
      { kind: "overseas", amount: 200, count: 1, dayOfMonth: 3 },
      { kind: "ai-subscription", amount: 300000, count: 1, dayOfMonth: 4 },
      { kind: "hospital", amount: 40000, count: 2, dayOfMonth: 6 },
      { kind: "ott", amount: 7000, count: 1, dayOfMonth: 5 },
      { kind: "membership", amount: 7890, count: 1, dayOfMonth: 6 },
      { kind: "online-shopping", amount: 120000, count: 4, dayOfMonth: 8 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "night-owl",
    name: "1인 가구 · 야간형",
    description:
      "퇴근 후 21시 이후 온라인 쇼핑·택시·야식, 편의점 잦은 이용, 통신요금 자동납부. Mr.Life의 Night/TIME 할인이 실제로 얼마나 나오는지 봅니다.",
    items: [
      { kind: "living", amount: 300000, count: 8 },
      { kind: "convenience", amount: 60000, count: 12 },
      { kind: "online-shopping", amount: 200000, count: 6, toggles: ["night"] },
      { kind: "taxi", amount: 40000, count: 4, toggles: ["night"] },
      { kind: "dining", amount: 150000, count: 4, toggles: ["night"] },
      { kind: "telecom", amount: 60000, count: 1, toggles: ["autopay"] },
      { kind: "ott", amount: 17000, count: 1 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "weekend-family",
    name: "주말 외식·장보기 가족",
    description:
      "주말 마트 장보기와 외식, SOL페이 주말 배달, 병원·약국, 공과금 자동납부. Point Plan 주말 외식 적립과 Mr.Life 주말 마트 할인이 겨룹니다.",
    items: [
      { kind: "living", amount: 500000, count: 10 },
      { kind: "mart", amount: 300000, count: 4, toggles: ["weekend"] },
      { kind: "dining", amount: 300000, count: 5, toggles: ["weekend"] },
      {
        kind: "delivery",
        amount: 100000,
        count: 4,
        toggles: ["weekend", "solpay"],
      },
      { kind: "hospital", amount: 30000, count: 2 },
      { kind: "pharmacy", amount: 20000, count: 2 },
      { kind: "telecom", amount: 90000, count: 1, toggles: ["autopay"] },
      { kind: "electricity", amount: 50000, count: 1, toggles: ["autopay"] },
      { kind: "gas", amount: 40000, count: 1, toggles: ["autopay"] },
      { kind: "ott", amount: 17000, count: 1 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "traveler",
    name: "해외 결제·여행 많음",
    description:
      "해외 직구·여행·해외 구독 월 $500, 국내 항공권·KTX·면세점, 큰 생활비. 마일 가치 가정에 따라 Air One이 유리한지, SOL트래블의 해외 수수료 면제(전월 국내 40만↑)가 순위를 바꾸는지 봅니다.",
    items: [
      { kind: "living", amount: 800000, count: 12 },
      { kind: "overseas", amount: 500, count: 3 },
      { kind: "airline", amount: 300000, count: 1 },
      { kind: "rail", amount: 120000, count: 2 },
      { kind: "dutyfree", amount: 200000, count: 1 },
      { kind: "dining", amount: 200000, count: 4 },
      { kind: "online-shopping", amount: 150000, count: 3 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "kbpay-life",
    name: "KB Pay 중심 생활",
    description:
      "결제 대부분을 KB Pay로: 편의점·외식·패션몰은 KB Pay 할인과 영역 할인이 중복되고, 통신요금은 둘 중 하나만 적용됩니다(중복 불가). KB YOU Wish up의 부분 중복 규칙이 실제로 어떻게 갈리는지 봅니다.",
    items: [
      { kind: "living", amount: 350000, count: 8 },
      { kind: "convenience", amount: 70000, count: 14, toggles: ["kbpay"] },
      { kind: "dining", amount: 250000, count: 6, toggles: ["kbpay"] },
      { kind: "fashion", amount: 150000, count: 2, toggles: ["kbpay"] },
      { kind: "coffee", amount: 60000, count: 10, toggles: ["kbpay"] },
      {
        kind: "telecom",
        amount: 65000,
        count: 1,
        toggles: ["autopay", "kbpay"],
      },
      { kind: "ott", amount: 17000, count: 1 },
      { kind: "parking", amount: 40000, count: 4, toggles: ["kbpay"] },
      { kind: "hospital", amount: 40000, count: 2 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "commuter",
    name: "출퇴근 직장인",
    description:
      "버스·지하철로 출퇴근, 아침 커피, 점심 외식, 편의점, 통신·OTT 정기결제, 온라인 쇼핑은 즉시결제 습관. K-패스 10%(연회비 8천)와 Z work 출퇴근 10%, 처음의 오늘도 5%가 겨룹니다 — K-패스의 정부 환급(20~53%)은 계산 밖이니 교통이 많다면 실제 격차는 더 큽니다.",
    items: [
      { kind: "living", amount: 300000, count: 6, toggles: ["immediate"] },
      { kind: "transit", amount: 66000, count: 44 },
      { kind: "coffee", amount: 99000, count: 18 },
      { kind: "dining", amount: 144000, count: 12 },
      { kind: "convenience", amount: 80000, count: 10 },
      {
        kind: "online-shopping",
        amount: 90000,
        count: 3,
        toggles: ["immediate"],
      },
      { kind: "telecom", amount: 65000, count: 1, toggles: ["autopay"] },
      { kind: "ott", amount: 17000, count: 1 },
      { kind: "membership", amount: 7890, count: 1 },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "family-living",
    name: "가족 소비 (병원·학원·주유·관리비)",
    description:
      "병원·약국, 학원, 주유 2회, 아파트 관리비 자동납부, 온라인 장보기. Z family의 영역별 한도, 굿데이의 구간별 이용금액 한도(학원 월 30만!), Hi-Point의 구간별 적립이 겨룹니다 — 관리비는 대부분 카드의 실적에서 빠지는 함정도 함께 봅니다.",
    items: [
      { kind: "living", amount: 400000, count: 8 },
      { kind: "online-shopping", amount: 200000, count: 5 },
      { kind: "hospital", amount: 60000, count: 2 },
      { kind: "pharmacy", amount: 20000, count: 2 },
      { kind: "academy", amount: 400000, count: 1 },
      { kind: "fuel", amount: 80000, count: 2 },
      { kind: "aptfee", amount: 250000, count: 1, toggles: ["autopay"] },
      { kind: "gas", amount: 40000, count: 1, toggles: ["autopay"] },
      { kind: "telecom", amount: 90000, count: 1, toggles: ["autopay"] },
    ],
    months: 12,
    feeMode: "acquisition",
  },
  {
    id: "tier-edge",
    name: "실적 경계선 (월 29만원)",
    description:
      "생활비 25만 + 쿠팡 4만(4회): 국민행복 첫 실적 구간(30만원)에 1만원 모자라 통합할인한도가 0이 됩니다. 생활비를 1만원만 올려 보세요. (연회비는 '보유 중' 기준으로 계산)",
    source: "fixtures/scenarios/tier-edge-below-300k.yaml · 골든 G10",
    items: [
      { kind: "living", amount: 250000, count: 1, dayOfMonth: 10 },
      { kind: "online-shopping", amount: 40000, count: 4, dayOfMonth: 8 },
    ],
    months: 12,
    feeMode: "existing_portfolio",
  },
];

/** Presentation + assumption metadata per catalog card. */
export interface CardMeta {
  short: string;
  color: string;
  /** Assumptions sent for unresolved values, given the current settings. */
  assumptions: (settings: {
    mileValue: number;
    mpointValue: number;
    fuelPrice: number;
  }) => Assumption[];
  note?: string;
  /** 신규발급 중단 — still comparable for existing holders, flagged in UI. */
  discontinued?: boolean;
}

export const CARD_META: Record<string, CardMeta> = {
  "shinhan-happy": {
    short: "국민행복",
    color: "#d97706",
    assumptions: () => [],
  },
  "shinhan-simple-plan": {
    short: "Simple Plan",
    color: "#2563eb",
    assumptions: () => [],
  },
  "shinhan-mrlife": {
    short: "Mr.Life",
    color: "#059669",
    assumptions: () => [],
  },
  "shinhan-point-plan": {
    short: "Point Plan",
    color: "#7c3aed",
    assumptions: () => [
      {
        path: "benefits.weekend-dining.limits.eligible_transactions.calendar_day.selection",
        value: "chronological",
        note: "가정: 하루 여러 건 중 첫 건 (약관이 선택 기준을 명시하지 않음)",
      },
      {
        path: "benefits.weekend-dining.limits.eligible_transactions.calendar_month.selection",
        value: "chronological",
        note: "가정: 월 여러 건 중 앞선 건들 (약관이 선택 기준을 명시하지 않음)",
      },
    ],
    note: "주말 외식 적립의 선택 기준은 약관에 없어 '시간순'으로 가정",
  },
  "shinhan-air-one": {
    short: "Air One",
    color: "#db2777",
    assumptions: (s) => [
      {
        path: "card.points.kal-miles.value_per_point",
        value: { KRW: s.mileValue },
        note: "사용자 가정: 대한항공 1마일의 원화 가치",
      },
    ],
    note: "마일 가치는 사용자 가정 (아래 '조건'에서 조절)",
  },
  "shinhan-sol-travel": {
    short: "SOL트래블",
    color: "#0284c7",
    assumptions: () => [],
  },
  "hyundai-zero-edition3-discount": {
    short: "ZERO(할인)",
    color: "#475569",
    assumptions: () => [],
  },
  "hyundai-zero-edition3-point": {
    short: "ZERO(포인트)",
    color: "#dc2626",
    assumptions: (s) => [
      {
        path: "card.points.mpoint.value_per_point",
        value: { KRW: s.mpointValue },
        note: "사용자 가정: M포인트 1점의 원화 가치",
      },
    ],
    note: "M포인트 가치는 사용자 가정 (아래 '조건'에서 조절)",
  },
  "kb-you-wish-up": {
    short: "KB Wish up",
    color: "#a16207",
    assumptions: () => [],
  },
  "shinhan-cheoeum": {
    short: "처음",
    color: "#0f766e",
    assumptions: () => [
      {
        path: "benefits.telecom-10.limits.eligible_transactions.selection",
        value: "chronological",
        note: "가정: 통신 월 1회는 첫 자동납부 건 (약관이 선택 기준을 명시하지 않음)",
      },
    ],
    note: "통신 월 1회의 선택 기준은 약관에 없어 '시간순'으로 가정",
  },
  "hyundai-zwork-edition2": {
    short: "Z work",
    color: "#4f46e5",
    assumptions: () => [
      {
        path: "spend_metrics.previous-month-spend.date_basis",
        value: "occurred_date",
        note: "가정: 전월 이용금액은 이용일 기준 (약관 요약이 산정 기준을 명시하지 않음)",
      },
    ],
    note: "전월 실적 산정 기준은 약관 요약에 없어 '이용일 기준'으로 가정",
  },
  "kb-my-wesh": {
    short: "My WE:SH",
    color: "#65a30d",
    assumptions: () => [],
    note: "더욱 진심 서비스는 '먹는데 진심' 팩 선택 기준",
  },
  "shinhan-hipoint": {
    short: "Hi-Point",
    color: "#c026d3",
    assumptions: (s) => [
      {
        path: "benefits.fuel-soil.reward",
        value: {
          points_per_unit: {
            points: "mysh",
            unit: { KRW: Math.max(1, Math.round(s.fuelPrice)) },
            points_per_unit: 60,
            accrual: "per_transaction",
          },
        },
        note: "사용자 가정: 기준유가 (S-OIL 고시 휘발유가)",
      },
      {
        path: "benefits.fuel-soil.limits.eligible_transactions.selection",
        value: "chronological",
        note: "가정: 주유 월 2회는 이용 순서대로 (약관이 선택 기준을 명시하지 않음)",
      },
      {
        path: "benefits.fuel-hd.reward",
        value: {
          points_per_unit: {
            points: "mysh",
            unit: { KRW: Math.max(1, Math.round(s.fuelPrice)) },
            points_per_unit: 60,
            accrual: "per_transaction",
          },
        },
        note: "사용자 가정: 기준유가 (에이치디현대오일뱅크 고시 휘발유가)",
      },
      {
        path: "benefits.fuel-hd.limits.eligible_transactions.selection",
        value: "chronological",
        note: "가정: 주유 월 2회는 이용 순서대로 (약관이 선택 기준을 명시하지 않음)",
      },
    ],
    note: "적립률이 전월 실적 구간(50만·100만·150만)에 따라 1~5%/0.2~2%로 변함 · 주유 60P/ℓ는 기준유가 가정(아래 '조건'에서 조절)",
    discontinued: true,
  },
  "hyundai-zfamily-edition2": {
    short: "Z family",
    color: "#ea580c",
    assumptions: () =>
      ["online-mall-10", "hospital-pharmacy-10", "academy-10", "fuel-10"].map(
        (rule) => ({
          path: `benefits.${rule}.limits.eligible_transactions.selection`,
          value: "chronological",
          note: "가정: 1일 1회는 이용 순서 기준 (약관은 매출전표 접수 순서 — 원장에서 관측 불가)",
        }),
      ),
    note: "영역별 1일 1회 할인은 '전표 접수 순서' 기준이라 이용 순서로 가정",
  },
  "kb-goodday": {
    short: "굿데이",
    color: "#9f1239",
    assumptions: (s) => [
      {
        path: "spend_metrics.collected-billing.date_basis",
        value: "occurred_date",
        note: "가정: '전월 결제회수실적'을 이용일 기준 전월 사용액으로 근사 (약관이 산정 기준을 정의하지 않음)",
      },
      {
        path: "benefits.fuel-per-liter.reward",
        value: {
          percentage_off:
            Math.round((60 / Math.max(1, s.fuelPrice)) * 1000) / 1000,
        },
        note: "사용자 가정: 주유 할인율 = 60원 ÷ 기준유가 (아래 '조건'에서 조절)",
      },
    ],
    note: "모든 한도가 '월 할인제공 이용금액'(결제금액 기준) — 구간별(30만·60만·120만)로 커집니다 · 교통형 선택 기준",
  },
  "kb-kpass": {
    short: "K-패스",
    color: "#0891b2",
    assumptions: () => [],
    note: "K-패스 정부 환급(월 15회↑ 이용 시 20~53%)은 카드 밖의 혜택이라 계산에 포함하지 않음 — 대중교통이 많다면 실제 가치는 표시보다 큽니다",
  },
  "hyundai-zero-up-discount": {
    short: "ZERO Up",
    color: "#57534e",
    assumptions: () => [],
    note: "실적·한도 없음 · 추가 1.6%는 건당 10만원 이상 단일 결제에만 — 결제 횟수를 줄여 건당 금액을 키우면 유리해집니다",
  },
};

export const DEFAULT_CARDS = Object.keys(CARD_META);

export function cardShort(cardId: string, fallback?: string): string {
  return CARD_META[cardId]?.short ?? fallback ?? cardId;
}

export function cardColor(cardId: string | null): string {
  if (!cardId) return "var(--tie)";
  return CARD_META[cardId]?.color ?? "#888";
}
