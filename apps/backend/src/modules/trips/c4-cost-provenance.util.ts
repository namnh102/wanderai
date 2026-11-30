/**
 * C4 Strict Cost Provenance: Mixed-Party Pricing, Per-Entry Visit Continuity & Route-Ticket Coverage.
 *
 * Core invariants:
 * 1. Matching `placeId` ONLY confirms place identity — it NEVER by itself verifies `estimatedCost`.
 * 2. Mixed-party composition (`2 người lớn + 1 sinh viên` === `1 sinh viên + 2 người lớn`) is parsed
 *    order-independently into canonical audience counts. If total headcount is generic (`3 người`) or
 *    tier counts do not match declared total (`4 người gồm 2 người lớn + 1 sinh viên`), `isPartyComplete`
 *    is `false`, the item is NEVER labeled `'VERIFIED'`, and the missing basis is explicitly recorded.
 * 3. `SINGLE_POI` (`/lượt` per-entry tickets) ONLY share admission (`0đ` `'Cùng lượt tham quan · Đã xác minh'`)
 *    across consecutive activities within the SAME continuous visit. Once the traveler leaves for another POI
 *    (e.g. `Bảo tàng → Tháp Đồng Hồ → Bảo tàng`) or crosses a closure window, returning checks `reentryPolicy`:
 *    when `'UNKNOWN'`, the return visit is NEVER inferred free and stays unverified.
 * 4. `ROUTE_TICKET` / `AREA_TICKET` synchronization across Preview & Saved (`GET /trips/:id`):
 *    `'Đã gồm trong vé tuyến · Đã xác minh'` is shown ONLY when a valid verified ticket purchase exists in
 *    that day's itinerary AND that ticket variant's `coveredPlaceIds` explicitly covers the stop.
 *    AI-generated prose in `notes` is strictly for human explanation and NEVER drives classification.
 */

export type ItemCostProvenanceStatus = 'VERIFIED' | 'ESTIMATED' | 'UNKNOWN';

export type TravelerAudienceCategory =
  | 'adult'
  | 'resident_danang'
  | 'student'
  | 'child'
  | 'senior'
  | 'infant_free';

export const CANONICAL_AUDIENCE_ORDER: ReadonlyArray<TravelerAudienceCategory> = [
  'adult',
  'resident_danang',
  'student',
  'child',
  'senior',
  'infant_free',
];

export type CuratedPricingMode =
  | 'SINGLE_POI'
  | 'FREE'
  | 'ROUTE_TICKET'
  | 'AREA_TICKET'
  | 'UNVERIFIED';

export type SinglePoiReentryPolicy =
  | 'ALLOWED_SAME_DAY'
  | 'CHARGE_PER_ENTRY'
  | 'UNKNOWN';

export interface VerifiedTicketVariantRule {
  code: string;
  labelVi: string;
  audienceUnitPrices: Partial<Record<TravelerAudienceCategory, number>>;
  coveredPlaceIds: ReadonlyArray<string>;
  routeCuesFold?: ReadonlyArray<string>;
}

export interface VerifiedPlacePricingRule {
  placeId: string;
  pricingMode: CuratedPricingMode;
  isVerifiedPrice: boolean;
  sourceUrl: string | null;
  checkedDate: string;
  /** Allowed verified per-person unit prices (VND) keyed by traveler audience category. */
  audienceUnitPrices?: Partial<Record<TravelerAudienceCategory, number[]>>;
  /** Explicit route/area/combo variants with exact stop coverage scope. */
  ticketVariants?: ReadonlyArray<VerifiedTicketVariantRule>;
  /** Shared ticket group ID (legacy/custom fallback when ticketVariants are not specified). */
  ticketGroupId?: string;
  /** Re-entry rule when returning to a SINGLE_POI after leaving for another place. */
  reentryPolicy?: SinglePoiReentryPolicy;
  /** Optional midday closure window `[startMin, endMin]` (e.g. `[720, 780]` for 12:00-13:00). */
  middayClosureWindow?: readonly [number, number];
}

export interface PlaceProvenanceSourceRow {
  sourceName?: string | null;
  rawData?: unknown;
}

export interface ParsedAudienceContext {
  partySize: number;
  /** Non-null ONLY when party is 100% homogeneous and complete (backwards-compatible). */
  audience: TravelerAudienceCategory | null;
  audienceLabelVi: string | null;
  isAudienceExplicit: boolean;
  /** Canonical per-tier headcounts (`adult`, `student`, etc.). */
  tierCounts: Partial<Record<TravelerAudienceCategory, number>>;
  /** True ONLY when `tierSum > 0`, `unaccountedCount === 0`, and `hasCountMismatch === false`. */
  isPartyComplete: boolean;
  hasCountMismatch: boolean;
  unaccountedCount: number;
  hasAnyPartyMention: boolean;
  canonicalPartyDescription: string | null;
  insufficientBasisReasonVi: string | null;
}

export interface CostProvenanceBreakdown {
  verifiedPlaceCostTotal: number;
  verifiedPlaceCostItemCount: number;
  verifiedFreeItemCount: number;
  unverifiedAiEstimatedCostTotal: number;
  unverifiedAiEstimatedItemCount: number;
  unknownCostItemCount: number;
}

export interface ClassifiedCostItemResult {
  costStatus: ItemCostProvenanceStatus;
  costBadgeVi: string;
  isVerifiedFree: boolean;
  costSourceVerified: boolean;
  verifiedSourceUrl: string | null;
  provenanceNoteTag: string | null;
}

export interface DayCostClassificationItemInput {
  estimatedCost: number | null | undefined;
  resolvedPlaceId: string | null | undefined;
  placeSources?: ReadonlyArray<PlaceProvenanceSourceRow> | null;
  activity?: string | null;
  startTime?: string | null;
  endTime?: string | null;
  notes?: string | null;
}

const VERIFIED_NOTE_MARKER_RE = /\[Nguồn giá đã xác minh:\s*([^\]]+)\]/i;
const ALL_SYSTEM_MARKERS_GLOBAL_RE =
  /\s*\[(?:Nguồn giá đã xác minh|Chưa đủ căn cứ xác minh giá vé|Chưa xác minh điều kiện tái vào cửa):\s*[^\]]+\]/gi;

const VIET_NUMBER_WORDS: Record<string, number> = {
  mười: 10,
  chín: 9,
  tám: 8,
  bảy: 7,
  sáu: 6,
  sau: 6,
  năm: 5,
  nam: 5,
  bốn: 4,
  bon: 4,
  tư: 4,
  ba: 3,
  hai: 2,
  một: 1,
  mot: 1,
};

const AUDIENCE_LABELS_VI: Record<TravelerAudienceCategory, string> = {
  adult: 'người lớn',
  resident_danang: 'thường trú Đà Nẵng',
  student: 'sinh viên',
  child: 'trẻ em/học sinh',
  senior: 'người cao tuổi',
  infant_free: 'trẻ nhỏ miễn phí',
};

function foldVi(text: string | null | undefined): string {
  if (!text) return '';
  return text
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'd')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
}

const VHL_BAY_ID = 'ade2140c-7945-4044-b99a-b1a028edce9e';
const THIEN_CUNG_ID = '9a979427-a0bb-421d-b75f-2a6ee79b120b';
const DAU_GO_ID = '9fbcb0b4-27bc-4482-a8e3-8be6e3c72677';
const NGU_HANH_SON_ID = '6f758ad7-5685-57b5-9913-d28e15bdb7c5';
const LINH_UNG_NHS_ID = '5fc0994a-e578-4a25-b375-7f079e6dc3ba';

const HALONG_BAY_VARIANTS: ReadonlyArray<VerifiedTicketVariantRule> = [
  {
    code: 'VHL1',
    labelVi: 'Tuyến VHL1',
    audienceUnitPrices: { adult: 250000, senior: 125000, child: 200000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 1', 'vhl1', 'tuyen so 1'],
  },
  {
    code: 'VHL5',
    labelVi: 'Tuyến VHL5',
    audienceUnitPrices: { adult: 250000, senior: 125000, child: 200000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 5', 'vhl5', 'tuyen so 5', 'soi sim'],
  },
  {
    code: 'VHL2',
    labelVi: 'Tuyến VHL2',
    audienceUnitPrices: { adult: 250000, senior: 125000, child: 200000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
    routeCuesFold: ['tuyen 2', 'vhl2', 'tuyen so 2', 'sung sot', 'ti top', 'titop', 'hang luon'],
  },
  {
    code: 'VHL3',
    labelVi: 'Tuyến VHL3',
    audienceUnitPrices: { adult: 200000, senior: 100000, child: 160000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
    routeCuesFold: ['tuyen 3', 'vhl3', 'tuyen so 3', 'cua van', 'ba ham', 'tien ong'],
  },
  {
    code: 'VHL4',
    labelVi: 'Tuyến VHL4',
    audienceUnitPrices: { adult: 200000, senior: 100000, child: 160000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
    routeCuesFold: ['tuyen 4', 'vhl4', 'tuyen so 4', 'vung vieng', 'hang co', 'hang thay'],
  },
  {
    code: 'VHL7',
    labelVi: 'Tuyến VHL7',
    audienceUnitPrices: { adult: 600000, senior: 300000, child: 480000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 7', 'vhl7', 'tuyen so 7'],
  },
  {
    code: 'VHL_BEACH',
    labelVi: 'Tuyến ven bờ',
    audienceUnitPrices: { adult: 70000, senior: 35000, child: 56000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
    routeCuesFold: ['ven bo', 'bai tam'],
  },
  {
    code: 'VHL_NEARSHORE',
    labelVi: 'Tuyến 150k',
    audienceUnitPrices: { adult: 150000, senior: 75000, child: 120000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
  },
  {
    code: 'VHL_OVERNIGHT_500',
    labelVi: 'Lưu trú đêm 500k',
    audienceUnitPrices: { adult: 500000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
  },
  {
    code: 'VHL_OVERNIGHT_550',
    labelVi: 'Lưu trú đêm 550k',
    audienceUnitPrices: { adult: 550000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
  },
  {
    code: 'VHL_OVERNIGHT_650',
    labelVi: 'Lưu trú đêm 650k',
    audienceUnitPrices: { adult: 650000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
  },
  {
    code: 'VHL_OVERNIGHT_750',
    labelVi: 'Lưu trú đêm 750k',
    audienceUnitPrices: { adult: 750000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID],
  },
];

const CAVE_VHL1_VARIANTS: ReadonlyArray<VerifiedTicketVariantRule> = [
  {
    code: 'VHL1',
    labelVi: 'Tuyến VHL1',
    audienceUnitPrices: { adult: 250000, senior: 125000, child: 200000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 1', 'vhl1', 'tuyen so 1'],
  },
  {
    code: 'VHL5',
    labelVi: 'Tuyến VHL5',
    audienceUnitPrices: { adult: 250000, senior: 125000, child: 200000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 5', 'vhl5', 'tuyen so 5', 'soi sim'],
  },
  {
    code: 'VHL7',
    labelVi: 'Tuyến VHL7',
    audienceUnitPrices: { adult: 600000, senior: 300000, child: 480000, infant_free: 0 },
    coveredPlaceIds: [VHL_BAY_ID, THIEN_CUNG_ID, DAU_GO_ID],
    routeCuesFold: ['tuyen 7', 'vhl7', 'tuyen so 7'],
  },
];

const NGU_HANH_SON_VARIANTS: ReadonlyArray<VerifiedTicketVariantRule> = [
  {
    code: 'NHS_THUY_SON',
    labelVi: 'Khu Ngọn Thủy Sơn',
    audienceUnitPrices: { adult: 40000, student: 10000, child: 10000, infant_free: 0 },
    coveredPlaceIds: [NGU_HANH_SON_ID, LINH_UNG_NHS_ID],
    routeCuesFold: ['thuy son', 'linh ung', 'non nuoc', 'huyen khong'],
  },
  {
    code: 'NHS_AM_PHU',
    labelVi: 'Động Âm Phủ',
    audienceUnitPrices: { adult: 20000, student: 7000, child: 7000, infant_free: 0 },
    coveredPlaceIds: [NGU_HANH_SON_ID],
    routeCuesFold: ['am phu', 'dong am phu'],
  },
  {
    code: 'NHS_COMBO',
    labelVi: 'Combo Thủy Sơn + Động Âm Phủ',
    audienceUnitPrices: { adult: 60000, student: 17000, child: 17000, infant_free: 0 },
    coveredPlaceIds: [NGU_HANH_SON_ID, LINH_UNG_NHS_ID],
    routeCuesFold: ['combo', 'thuy son va dong am phu'],
  },
];

export const CURATED_LO1_VERIFIED_PRICING: Readonly<
  Record<string, VerifiedPlacePricingRule>
> = {
  // Bảo tàng Quảng Ninh — NQ 131/2018/NQ-HĐND (vé theo lượt, nghỉ trưa 12:00-13:00, chưa xác minh tái vào cửa)
  '8f2b5a69-1293-4efe-8fc5-3a74193edd0f': {
    placeId: '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
    pricingMode: 'SINGLE_POI',
    isVerifiedPrice: true,
    sourceUrl: 'https://baotangthuvienquangninh.vn/vi',
    checkedDate: '2026-11-27',
    reentryPolicy: 'UNKNOWN',
    middayClosureWindow: [12 * 60, 13 * 60],
    audienceUnitPrices: {
      adult: [40000],
      student: [20000],
      child: [10000],
      infant_free: [0],
    },
  },
  // Tháp Đồng Hồ Hạ Long — chưa xác minh giá
  '65562a67-84ff-44a0-990d-31917a2a9bd0': {
    placeId: '65562a67-84ff-44a0-990d-31917a2a9bd0',
    pricingMode: 'UNVERIFIED',
    isVerifiedPrice: false,
    sourceUrl: null,
    checkedDate: '2026-11-27',
  },
  // Vịnh Hạ Long — vé tuyến VHL1..VHL8
  [VHL_BAY_ID]: {
    placeId: VHL_BAY_ID,
    pricingMode: 'ROUTE_TICKET',
    isVerifiedPrice: true,
    sourceUrl: 'https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long',
    checkedDate: '2026-11-27',
    ticketVariants: HALONG_BAY_VARIANTS,
    audienceUnitPrices: {
      adult: [250000, 200000, 150000, 600000, 70000, 550000, 750000, 500000, 650000],
      senior: [125000, 100000, 75000, 300000, 35000],
      child: [200000, 160000, 120000, 480000, 56000],
      infant_free: [0],
    },
  },
  // Động Thiên Cung — thuộc tuyến VHL1/VHL5/VHL7
  [THIEN_CUNG_ID]: {
    placeId: THIEN_CUNG_ID,
    pricingMode: 'ROUTE_TICKET',
    isVerifiedPrice: true,
    sourceUrl: 'https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long',
    checkedDate: '2026-11-27',
    ticketVariants: CAVE_VHL1_VARIANTS,
    audienceUnitPrices: {
      adult: [250000, 600000],
      senior: [125000, 300000],
      child: [200000, 480000],
      infant_free: [0],
    },
  },
  // Hang Đầu Gỗ — thuộc tuyến VHL1/VHL5/VHL7
  [DAU_GO_ID]: {
    placeId: DAU_GO_ID,
    pricingMode: 'ROUTE_TICKET',
    isVerifiedPrice: true,
    sourceUrl: 'https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long',
    checkedDate: '2026-11-27',
    ticketVariants: CAVE_VHL1_VARIANTS,
    audienceUnitPrices: {
      adult: [250000, 600000],
      senior: [125000, 300000],
      child: [200000, 480000],
      infant_free: [0],
    },
  },
  // Tổ hợp giải trí Sun World Hạ Long
  '1a95430d-289d-4663-91b8-ae64ede4f9a4': {
    placeId: '1a95430d-289d-4663-91b8-ae64ede4f9a4',
    pricingMode: 'SINGLE_POI',
    isVerifiedPrice: true,
    sourceUrl: 'https://sunworld.vn/operations',
    checkedDate: '2026-11-27',
    reentryPolicy: 'UNKNOWN',
    ticketVariants: [
      {
        code: 'SUNWORLD_HL_COUNTER',
        labelVi: 'Vé tại quầy',
        audienceUnitPrices: { adult: 380000, child: 280000, infant_free: 0 },
        coveredPlaceIds: ['1a95430d-289d-4663-91b8-ae64ede4f9a4'],
      },
      {
        code: 'SUNWORLD_HL_ONLINE',
        labelVi: 'Vé online',
        audienceUnitPrices: { adult: 369000, child: 272000, infant_free: 0 },
        coveredPlaceIds: ['1a95430d-289d-4663-91b8-ae64ede4f9a4'],
        routeCuesFold: ['online', 'truc tuyen'],
      },
    ],
    audienceUnitPrices: {
      adult: [380000, 369000],
      child: [280000, 272000],
      infant_free: [0],
    },
  },
  // Cảng tàu khách quốc tế Hạ Long — chưa xác minh
  '871a6ee7-1d46-49bb-957a-ff50260b1f3b': {
    placeId: '871a6ee7-1d46-49bb-957a-ff50260b1f3b',
    pricingMode: 'UNVERIFIED',
    isVerifiedPrice: false,
    sourceUrl: null,
    checkedDate: '2026-11-27',
  },
  // Chợ Hạ Long II — chưa xác minh
  '6215446b-2fdd-4014-aacf-23de6e45e264': {
    placeId: '6215446b-2fdd-4014-aacf-23de6e45e264',
    pricingMode: 'UNVERIFIED',
    isVerifiedPrice: false,
    sourceUrl: null,
    checkedDate: '2026-11-27',
  },
  // Cầu Rồng — miễn phí có nguồn
  '9974ff88-5418-5867-ae49-1b72e0f0861f': {
    placeId: '9974ff88-5418-5867-ae49-1b72e0f0861f',
    pricingMode: 'FREE',
    isVerifiedPrice: true,
    sourceUrl: 'https://danangfantasticity.com/cac-cay-cau/cau-rong',
    checkedDate: '2026-11-27',
  },
  // Bãi biển Mỹ Khê — miễn phí tắm biển có nguồn
  '2f202acf-c2bb-526a-9803-aaca142ffdad': {
    placeId: '2f202acf-c2bb-526a-9803-aaca142ffdad',
    pricingMode: 'FREE',
    isVerifiedPrice: true,
    sourceUrl:
      'https://baochinhphu.vn/gia-thu-tien-dich-vu-tai-cac-khu-nha-tam-nuoc-ngot-ven-bien-10277983.htm',
    checkedDate: '2026-11-27',
  },
  // Danh thắng Ngũ Hành Sơn (Thủy Sơn vs Động Âm Phủ vs Combo)
  [NGU_HANH_SON_ID]: {
    placeId: NGU_HANH_SON_ID,
    pricingMode: 'AREA_TICKET',
    isVerifiedPrice: true,
    sourceUrl: 'https://nguhanhson.org/',
    checkedDate: '2026-11-27',
    ticketVariants: NGU_HANH_SON_VARIANTS,
    audienceUnitPrices: {
      adult: [40000, 20000, 60000],
      student: [10000, 7000, 17000],
      child: [10000, 7000, 17000],
      infant_free: [0],
    },
  },
  // Bảo tàng Điêu khắc Chăm Đà Nẵng
  'a24d48ff-59d6-5e53-af77-36448e60d1cc': {
    placeId: 'a24d48ff-59d6-5e53-af77-36448e60d1cc',
    pricingMode: 'SINGLE_POI',
    isVerifiedPrice: true,
    sourceUrl: 'https://chammuseum.vn/ve-tham-quan/',
    checkedDate: '2026-11-27',
    reentryPolicy: 'UNKNOWN',
    audienceUnitPrices: {
      adult: [60000],
      student: [20000],
      resident_danang: [20000],
      child: [0],
      senior: [0],
      infant_free: [0],
    },
  },
  // Chùa Linh Ứng Non Nước — thuộc khu kiểm soát vé Ngọn Thủy Sơn
  [LINH_UNG_NHS_ID]: {
    placeId: LINH_UNG_NHS_ID,
    pricingMode: 'AREA_TICKET',
    isVerifiedPrice: true,
    sourceUrl: 'https://nguhanhson.org/',
    checkedDate: '2026-11-27',
    ticketVariants: [
      {
        code: 'NHS_THUY_SON',
        labelVi: 'Khu Ngọn Thủy Sơn',
        audienceUnitPrices: { adult: 40000, student: 10000, child: 10000, infant_free: 0 },
        coveredPlaceIds: [NGU_HANH_SON_ID, LINH_UNG_NHS_ID],
        routeCuesFold: ['thuy son', 'linh ung', 'non nuoc'],
      },
    ],
    audienceUnitPrices: {
      adult: [40000],
      student: [10000],
      child: [10000],
      infant_free: [0],
    },
  },
  // Khu du lịch Bà Nà Hills
  '987f490f-b1c7-42cf-b92e-300d57fd8d5f': {
    placeId: '987f490f-b1c7-42cf-b92e-300d57fd8d5f',
    pricingMode: 'SINGLE_POI',
    isVerifiedPrice: true,
    sourceUrl: 'https://sunworld.vn/operations',
    checkedDate: '2026-11-27',
    reentryPolicy: 'UNKNOWN',
    audienceUnitPrices: {
      adult: [1000000],
      resident_danang: [650000],
      child: [800000],
      senior: [800000],
      infant_free: [0],
    },
  },
  // Bảo tàng Đà Nẵng
  'cb6cce60-8270-5f43-b9f7-42de2d7d7da3': {
    placeId: 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
    pricingMode: 'SINGLE_POI',
    isVerifiedPrice: true,
    sourceUrl:
      'https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/',
    checkedDate: '2026-11-27',
    reentryPolicy: 'UNKNOWN',
    audienceUnitPrices: {
      adult: [50000],
      student: [20000],
      resident_danang: [20000],
      child: [0],
      senior: [0],
      infant_free: [0],
    },
  },
  // Bánh Xèo Bà Dưỡng — chưa xác minh bảng giá 2026
  '62a874a9-13e2-44d2-95b5-30e980b98965': {
    placeId: '62a874a9-13e2-44d2-95b5-30e980b98965',
    pricingMode: 'UNVERIFIED',
    isVerifiedPrice: false,
    sourceUrl: null,
    checkedDate: '2026-11-27',
  },
};

export function formatDotVnd(amount: number): string {
  return Math.max(0, Math.trunc(amount))
    .toString()
    .replace(/\B(?=(\d{3})+(?!\d))/g, '.');
}

export function formatCanonicalTierBreakdownVi(
  tierCounts: Partial<Record<TravelerAudienceCategory, number>>,
): string {
  const parts: string[] = [];
  for (const cat of CANONICAL_AUDIENCE_ORDER) {
    const cnt = tierCounts[cat] ?? 0;
    if (cnt > 0) {
      parts.push(`${cnt} ${AUDIENCE_LABELS_VI[cat]}`);
    }
  }
  return parts.join(' + ');
}

export function resolvePlacePricingRule(
  placeId: string | null | undefined,
  placeSources?: ReadonlyArray<PlaceProvenanceSourceRow> | null,
): VerifiedPlacePricingRule | null {
  if (!placeId || typeof placeId !== 'string') return null;
  const trimmedId = placeId.trim();
  if (!trimmedId) return null;

  if (Array.isArray(placeSources)) {
    for (const src of placeSources) {
      const raw = src?.rawData;
      if (raw && typeof raw === 'object') {
        const rec = raw as Record<string, unknown>;
        if (rec._legacy_no_price_provenance === true) {
          return null;
        }
        const custom = rec._verified_pricing;
        if (custom && typeof custom === 'object') {
          const c = custom as Record<string, unknown>;
          const isVerified = c.isVerifiedPrice === true;
          const sourceUrl =
            typeof c.sourceUrl === 'string' && c.sourceUrl.trim().length > 0
              ? c.sourceUrl.trim()
              : null;
          const pricingMode = (c.pricingMode as CuratedPricingMode) || 'UNVERIFIED';
          const reentryPolicy: SinglePoiReentryPolicy =
            c.reentryPolicy === 'ALLOWED_SAME_DAY' ||
            c.reentryPolicy === 'CHARGE_PER_ENTRY'
              ? c.reentryPolicy
              : 'UNKNOWN';
          return {
            placeId: trimmedId,
            pricingMode,
            isVerifiedPrice: isVerified && sourceUrl !== null,
            sourceUrl,
            checkedDate:
              typeof c.checkedDate === 'string' ? c.checkedDate : '2026-11-27',
            audienceUnitPrices: c.audienceUnitPrices as
              | Partial<Record<TravelerAudienceCategory, number[]>>
              | undefined,
            ticketVariants: Array.isArray(c.ticketVariants)
              ? (c.ticketVariants as VerifiedTicketVariantRule[])
              : undefined,
            ticketGroupId:
              typeof c.ticketGroupId === 'string' ? c.ticketGroupId : undefined,
            reentryPolicy,
          };
        }
      }
    }
  }

  return CURATED_LO1_VERIFIED_PRICING[trimmedId] ?? null;
}

const WORD_NUM_ALTERNATION = Object.keys(VIET_NUMBER_WORDS)
  .sort((a, b) => b.length - a.length)
  .join('|');
const QTY_PATTERN = `(\\d{1,2}|${WORD_NUM_ALTERNATION})`;

const SPECIFIC_ROLE_SCANNERS: ReadonlyArray<{
  cat: TravelerAudienceCategory;
  quantifiedRe: RegExp;
  bareRe: RegExp;
}> = [
  {
    cat: 'resident_danang',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*(?:người\\s+|khách\\s+|bạn\\s+)?thường\\s*trú\\s*(?:đà\\s*nẵng|quảng\\s*nam)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])(?:người\\s+|khách\\s+)?thường\\s*trú\\s*(?:đà\\s*nẵng|quảng\\s*nam)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
  {
    cat: 'infant_free',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*trẻ\\s*(?:em\\s*|nhỏ\\s*)?(?:miễn\\s*phí|dưới\\s*1[.,]2\\s*m|<\\s*1[.,]2\\s*m|dưới\\s*6\\s*tuổi|<\\s*6\\s*tuổi|dưới\\s*1\\s*m|<\\s*1\\s*m)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])trẻ\\s*(?:em\\s*|nhỏ\\s*)?(?:miễn\\s*phí|dưới\\s*1[.,]2\\s*m|<\\s*1[.,]2\\s*m|dưới\\s*6\\s*tuổi|<\\s*6\\s*tuổi|dưới\\s*1\\s*m|<\\s*1\\s*m)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
  {
    cat: 'senior',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*(?:người\\s*cao\\s*tuổi|cụ\\s*già)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])(?:người\\s*cao\\s*tuổi|cụ\\s*già)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
  {
    cat: 'student',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*(?:bạn\\s+|người\\s+)?(?:sinh\\s*viên|học\\s*viên)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])(?:sinh\\s*viên|học\\s*viên)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
  {
    cat: 'child',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*(?:em\\s+|bé\\s+)?(?:trẻ\\s*em\\s*\\/\\s*học\\s*sinh|học\\s*sinh|trẻ\\s*em)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])(?:trẻ\\s*em\\s*\\/\\s*học\\s*sinh|học\\s*sinh|trẻ\\s*em)(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
  {
    cat: 'adult',
    quantifiedRe: new RegExp(
      `(?<![/\\d])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*người\\s*lớn(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
    bareRe: new RegExp(
      `(?:^|[^\\p{L}\\p{N}])người\\s*lớn(?=$|[^\\p{L}\\p{N}])`,
      'giu',
    ),
  },
];

const ADDITIVE_GENERIC_RE = new RegExp(
  `(?:thêm|cùng\\s+với|đi\\s+cùng|kèm|cộng\\s+thêm|\\+)\\s*${QTY_PATTERN}\\s*(?:người|khách|bạn|thành\\s*viên)(?=$|[^\\p{L}\\p{N}])`,
  'giu',
);

const DECLARED_TOTAL_RE = new RegExp(
  `(?<![/\\d.,₫đ])(?:^|[^\\p{L}\\p{N}])${QTY_PATTERN}\\s*(?:người|khách|bạn|thành\\s*viên)(?=$|[^\\p{L}\\p{N}])`,
  'giu',
);

function parseQtyToken(rawQty: string): number {
  const s = rawQty.trim().toLowerCase();
  if (/^\d+$/.test(s)) {
    return Math.max(1, Number(s));
  }
  return VIET_NUMBER_WORDS[s] ?? 1;
}

function parseSingleTextParty(
  rawText: string | null | undefined,
  explicitPartySize?: number | null,
): ParsedAudienceContext {
  const raw = (rawText ?? '').trim();
  const chars = Array.from(raw.toLowerCase());
  const maskSpan = (start: number, end: number) => {
    for (let i = start; i < end && i < chars.length; i++) {
      chars[i] = ' ';
    }
  };

  const rawCounts: Partial<Record<TravelerAudienceCategory, number>> = {};
  let matchedAnyQuantified = false;

  for (const scanner of SPECIFIC_ROLE_SCANNERS) {
    const cur = chars.join('');
    scanner.quantifiedRe.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = scanner.quantifiedRe.exec(cur)) !== null) {
      const qty = parseQtyToken(m[1]);
      rawCounts[scanner.cat] = (rawCounts[scanner.cat] ?? 0) + qty;
      matchedAnyQuantified = true;
      // Preserve any leading boundary character if matched by `(?:^|[^\p{L}\p{N}])`
      const leadOffset = /^[\p{L}\p{N}]/u.test(m[0]) ? 0 : 1;
      maskSpan(m.index + leadOffset, m.index + m[0].length);
    }
  }

  const bareRoles: TravelerAudienceCategory[] = [];
  for (const scanner of SPECIFIC_ROLE_SCANNERS) {
    const cur = chars.join('');
    scanner.bareRe.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = scanner.bareRe.exec(cur)) !== null) {
      const leadOffset = /^[\p{L}\p{N}]/u.test(m[0]) ? 0 : 1;
      const startPos = m.index + leadOffset;
      const prefix = cur.slice(Math.max(0, startPos - 14), startPos);
      if (/(?:giá|vé|mức\s*thu|ưu\s*đãi|đối\s*tượng)\s*$/u.test(prefix)) {
        continue;
      }
      bareRoles.push(scanner.cat);
      maskSpan(startPos, m.index + m[0].length);
    }
  }

  let hasAmbiguousBareRole = false;
  if (bareRoles.length > 0) {
    if (
      !matchedAnyQuantified &&
      bareRoles.length === 1 &&
      (explicitPartySize == null || explicitPartySize === 1)
    ) {
      rawCounts[bareRoles[0]] = 1;
    } else {
      hasAmbiguousBareRole = true;
    }
  }

  const tierCounts: Partial<Record<TravelerAudienceCategory, number>> = {};
  let tierSum = 0;
  for (const cat of CANONICAL_AUDIENCE_ORDER) {
    const cnt = rawCounts[cat] ?? 0;
    if (cnt > 0) {
      tierCounts[cat] = cnt;
      tierSum += cnt;
    }
  }

  let additiveUnaccounted = 0;
  if (tierSum > 0) {
    const cur = chars.join('');
    ADDITIVE_GENERIC_RE.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = ADDITIVE_GENERIC_RE.exec(cur)) !== null) {
      additiveUnaccounted += parseQtyToken(m[1]);
      maskSpan(m.index, m.index + m[0].length);
    }
  }

  const declaredCandidates: number[] = [];
  {
    const cur = chars.join('');
    DECLARED_TOTAL_RE.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = DECLARED_TOTAL_RE.exec(cur)) !== null) {
      const leadOffset = /^[\p{L}\p{N}]/u.test(m[0]) ? 0 : 1;
      const startPos = m.index + leadOffset;
      const prefix = cur.slice(Math.max(0, startPos - 10), startPos);
      if (/(?:đồng|vnd|vnđ|đ|k)\s*\/\s*$/u.test(prefix)) {
        continue;
      }
      declaredCandidates.push(parseQtyToken(m[1]));
    }
  }

  const textDeclared = declaredCandidates.length > 0 ? declaredCandidates[0] : null;
  const cleanExplicitSize =
    typeof explicitPartySize === 'number' && Number.isFinite(explicitPartySize) && explicitPartySize > 0
      ? Math.trunc(explicitPartySize)
      : null;

  let effectiveDeclared = cleanExplicitSize ?? textDeclared;
  if (
    cleanExplicitSize !== null &&
    textDeclared !== null &&
    cleanExplicitSize !== textDeclared &&
    tierSum === cleanExplicitSize
  ) {
    effectiveDeclared = textDeclared;
  }

  const hasAnyPartyMention =
    tierSum > 0 ||
    textDeclared !== null ||
    additiveUnaccounted > 0 ||
    hasAmbiguousBareRole ||
    cleanExplicitSize !== null;

  if (!hasAnyPartyMention) {
    return {
      partySize: 1,
      audience: null,
      audienceLabelVi: null,
      isAudienceExplicit: false,
      tierCounts: {},
      isPartyComplete: false,
      hasCountMismatch: false,
      unaccountedCount: 1,
      hasAnyPartyMention: false,
      canonicalPartyDescription: null,
      insufficientBasisReasonVi: null,
    };
  }

  const tierDesc = formatCanonicalTierBreakdownVi(tierCounts);

  if (tierSum === 0) {
    const total = Math.max(1, effectiveDeclared ?? (additiveUnaccounted || 1));
    return {
      partySize: total,
      audience: null,
      audienceLabelVi: null,
      isAudienceExplicit: false,
      tierCounts: {},
      isPartyComplete: false,
      hasCountMismatch: hasAmbiguousBareRole,
      unaccountedCount: total,
      hasAnyPartyMention: true,
      canonicalPartyDescription: `${total} người`,
      insufficientBasisReasonVi: hasAmbiguousBareRole
        ? 'có hạng vé chưa nêu rõ số lượng người'
        : `chỉ nêu ${total} người, chưa rõ hạng vé từng người`,
    };
  }

  if (hasAmbiguousBareRole) {
    const total = Math.max(effectiveDeclared ?? 0, tierSum + 1);
    const unacc = Math.max(1, total - tierSum);
    return {
      partySize: total,
      audience: null,
      audienceLabelVi: null,
      isAudienceExplicit: false,
      tierCounts,
      isPartyComplete: false,
      hasCountMismatch: true,
      unaccountedCount: unacc,
      hasAnyPartyMention: true,
      canonicalPartyDescription: `${total} người (${tierDesc}, còn hạng vé chưa rõ số lượng)`,
      insufficientBasisReasonVi: `mới rõ ${tierDesc}, còn thành viên trong đoàn chưa rõ số lượng theo hạng vé`,
    };
  }

  if (additiveUnaccounted > 0) {
    const total = Math.max(effectiveDeclared ?? 0, tierSum + additiveUnaccounted);
    const unacc = Math.max(1, total - tierSum);
    return {
      partySize: total,
      audience: null,
      audienceLabelVi: null,
      isAudienceExplicit: false,
      tierCounts,
      isPartyComplete: false,
      hasCountMismatch: true,
      unaccountedCount: unacc,
      hasAnyPartyMention: true,
      canonicalPartyDescription: `${total} người (${tierDesc}, còn ${unacc} người chưa rõ hạng vé)`,
      insufficientBasisReasonVi: `tổng đoàn ${total} người nhưng mới rõ ${tierDesc} (còn ${unacc} người chưa rõ hạng vé)`,
    };
  }

  if (effectiveDeclared !== null && effectiveDeclared !== tierSum) {
    if (effectiveDeclared > tierSum) {
      const unacc = effectiveDeclared - tierSum;
      return {
        partySize: effectiveDeclared,
        audience: null,
        audienceLabelVi: null,
        isAudienceExplicit: false,
        tierCounts,
        isPartyComplete: false,
        hasCountMismatch: true,
        unaccountedCount: unacc,
        hasAnyPartyMention: true,
        canonicalPartyDescription: `${effectiveDeclared} người (${tierDesc}, còn ${unacc} người chưa rõ hạng vé)`,
        insufficientBasisReasonVi: `tổng đoàn ${effectiveDeclared} người nhưng mới rõ ${tierDesc} (còn ${unacc} người chưa rõ hạng vé)`,
      };
    }
    return {
      partySize: tierSum,
      audience: null,
      audienceLabelVi: null,
      isAudienceExplicit: false,
      tierCounts,
      isPartyComplete: false,
      hasCountMismatch: true,
      unaccountedCount: 0,
      hasAnyPartyMention: true,
      canonicalPartyDescription: `${tierDesc} (lệch tổng đoàn ${effectiveDeclared} người)`,
      insufficientBasisReasonVi: `số lượng từng hạng (${tierDesc} = ${tierSum} người) chưa khớp tổng đoàn đã nêu (${effectiveDeclared} người)`,
    };
  }

  const nonZeroCats = CANONICAL_AUDIENCE_ORDER.filter((c) => (tierCounts[c] ?? 0) > 0);
  const singleAud = nonZeroCats.length === 1 ? nonZeroCats[0] : null;

  return {
    partySize: tierSum,
    audience: singleAud,
    audienceLabelVi: singleAud ? AUDIENCE_LABELS_VI[singleAud] : tierDesc,
    isAudienceExplicit: true,
    tierCounts,
    isPartyComplete: true,
    hasCountMismatch: false,
    unaccountedCount: 0,
    hasAnyPartyMention: true,
    canonicalPartyDescription: tierDesc,
    insufficientBasisReasonVi: null,
  };
}

/**
 * Extracts explicit party composition (supporting mixed groups like `"2 người lớn + 1 sinh viên"`
 * in any order) WITHOUT double-counting when both `partyDescription` and `rawPrompt` are supplied.
 */
export function parseTravelerAudienceContext(params: {
  partySize?: number | null;
  partyDescription?: string | null;
  rawPrompt?: string | null;
}): ParsedAudienceContext {
  const hasDesc = Boolean(params.partyDescription && params.partyDescription.trim().length > 0);
  const hasPrompt = Boolean(params.rawPrompt && params.rawPrompt.trim().length > 0);

  if (!hasDesc && !hasPrompt) {
    return parseSingleTextParty('', params.partySize);
  }
  if (hasDesc && !hasPrompt) {
    return parseSingleTextParty(params.partyDescription, params.partySize);
  }
  if (!hasDesc && hasPrompt) {
    return parseSingleTextParty(params.rawPrompt, params.partySize);
  }

  const pDesc = parseSingleTextParty(params.partyDescription, null);
  const pPrompt = parseSingleTextParty(params.rawPrompt, null);
  const descTierCount = Object.keys(pDesc.tierCounts).length;
  const promptTierCount = Object.keys(pPrompt.tierCounts).length;

  if (descTierCount === 0 && promptTierCount > 0) {
    return parseSingleTextParty(
      params.rawPrompt,
      params.partySize ?? (pDesc.hasAnyPartyMention ? pDesc.partySize : null),
    );
  }
  if (descTierCount > 0 && promptTierCount === 0) {
    return parseSingleTextParty(
      params.partyDescription,
      params.partySize ?? (pPrompt.hasAnyPartyMention ? pPrompt.partySize : null),
    );
  }

  // Both have tiers (or neither has tiers): verify consistency and apply explicit partySize check
  const primaryText =
    pPrompt.hasCountMismatch || promptTierCount >= descTierCount
      ? params.rawPrompt
      : params.partyDescription;
  const parsedPrimary = parseSingleTextParty(primaryText, params.partySize);

  if (
    descTierCount > 0 &&
    promptTierCount > 0 &&
    formatCanonicalTierBreakdownVi(pDesc.tierCounts) !==
      formatCanonicalTierBreakdownVi(pPrompt.tierCounts)
  ) {
    return {
      ...parsedPrimary,
      audience: null,
      isAudienceExplicit: false,
      isPartyComplete: false,
      hasCountMismatch: true,
      insufficientBasisReasonVi:
        'thông tin thành phần đoàn không khớp giữa mô tả đoàn và câu yêu cầu',
    };
  }
  return parsedPrimary;
}

function parseHhmmMinutes(val: string | null | undefined): number | null {
  if (!val || typeof val !== 'string') return null;
  const m = val.trim().match(/^(\d{1,2}):(\d{2})$/);
  if (!m) return null;
  const hh = Number(m[1]);
  const mm = Number(m[2]);
  if (hh < 0 || hh > 23 || mm < 0 || mm > 59) return null;
  return hh * 60 + mm;
}

function isSameContinuousVisitSlot(
  rule: VerifiedPlacePricingRule,
  prevEndMin: number | null,
  currStartMin: number | null,
): boolean {
  if (prevEndMin !== null && currStartMin !== null) {
    const gap = currStartMin - prevEndMin;
    if (gap < 0 || gap > 90) {
      return false;
    }
    if (rule.middayClosureWindow) {
      const [closeStart, closeEnd] = rule.middayClosureWindow;
      if (prevEndMin <= closeStart && currStartMin >= closeEnd) {
        return false;
      }
    }
  }
  return true;
}

function computeSingleOptionPartyMatch(
  rule: VerifiedPlacePricingRule,
  tierCounts: Partial<Record<TravelerAudienceCategory, number>>,
): { total: number; perTierUnits: Array<{ cat: TravelerAudienceCategory; count: number; unit: number }> } | null {
  if (!rule.audienceUnitPrices) return null;
  let total = 0;
  const perTierUnits: Array<{ cat: TravelerAudienceCategory; count: number; unit: number }> = [];
  for (const cat of CANONICAL_AUDIENCE_ORDER) {
    const cnt = tierCounts[cat] ?? 0;
    if (cnt <= 0) continue;
    const allowed = rule.audienceUnitPrices[cat];
    if (!allowed || allowed.length !== 1) return null;
    total += allowed[0] * cnt;
    perTierUnits.push({ cat, count: cnt, unit: allowed[0] });
  }
  return perTierUnits.length > 0 ? { total, perTierUnits } : null;
}

function computeVariantPartyMatch(
  variant: VerifiedTicketVariantRule,
  tierCounts: Partial<Record<TravelerAudienceCategory, number>>,
): { total: number; perTierUnits: Array<{ cat: TravelerAudienceCategory; count: number; unit: number }> } | null {
  let total = 0;
  const perTierUnits: Array<{ cat: TravelerAudienceCategory; count: number; unit: number }> = [];
  for (const cat of CANONICAL_AUDIENCE_ORDER) {
    const cnt = tierCounts[cat] ?? 0;
    if (cnt <= 0) continue;
    const unit = variant.audienceUnitPrices[cat];
    if (typeof unit !== 'number') return null;
    total += unit * cnt;
    perTierUnits.push({ cat, count: cnt, unit });
  }
  return perTierUnits.length > 0 ? { total, perTierUnits } : null;
}

function formatVerifiedPartyBreakdownBody(
  perTierUnits: ReadonlyArray<{ cat: TravelerAudienceCategory; count: number; unit: number }>,
  totalCost: number,
  variantCode?: string | null,
): string {
  const prefix = variantCode ? `mã_vé=${variantCode} | ` : '';
  if (perTierUnits.length === 1) {
    const u = perTierUnits[0];
    if (totalCost === 0 && u.unit === 0) {
      return `${prefix}${u.count} ${AUDIENCE_LABELS_VI[u.cat]} × 0đ (miễn phí)`;
    }
    return `${prefix}${u.count} ${AUDIENCE_LABELS_VI[u.cat]} × ${formatDotVnd(u.unit)}đ/lượt`;
  }
  const terms = perTierUnits.map(
    (u) => `${u.count} ${AUDIENCE_LABELS_VI[u.cat]} × ${formatDotVnd(u.unit)}đ/lượt`,
  );
  return `${prefix}${terms.join(' + ')} = ${formatDotVnd(totalCost)}đ`;
}

function buildEffectiveVariantsForRule(
  rule: VerifiedPlacePricingRule,
): ReadonlyArray<VerifiedTicketVariantRule> {
  if (rule.ticketVariants && rule.ticketVariants.length > 0) {
    return rule.ticketVariants;
  }
  if (!rule.audienceUnitPrices) return [];

  // Fallback synthesis for custom `_verified_pricing` rules using legacy `audienceUnitPrices` + `ticketGroupId`
  const maxLen = Math.max(
    0,
    ...Object.values(rule.audienceUnitPrices).map((arr) => (Array.isArray(arr) ? arr.length : 0)),
  );
  const synthesized: VerifiedTicketVariantRule[] = [];
  for (let idx = 0; idx < maxLen; idx++) {
    const unitMap: Partial<Record<TravelerAudienceCategory, number>> = {};
    for (const cat of CANONICAL_AUDIENCE_ORDER) {
      const arr = rule.audienceUnitPrices[cat];
      if (arr && arr.length > 0) {
        unitMap[cat] = arr[Math.min(idx, arr.length - 1)];
      }
    }
    synthesized.push({
      code: rule.ticketGroupId || `${rule.placeId}_VAR_${idx + 1}`,
      labelVi: rule.ticketGroupId || 'Vé tham quan',
      audienceUnitPrices: unitMap,
      coveredPlaceIds: [rule.placeId],
    });
  }
  return synthesized;
}

function matchPaidTicketAgainstRule(params: {
  rule: VerifiedPlacePricingRule;
  party: ParsedAudienceContext;
  normalizedCost: number;
  explicitVariantCode?: string | null;
  activity?: string | null;
  rawPrompt?: string | null;
}): {
  matchedVariant: VerifiedTicketVariantRule | null;
  provenanceNoteTag: string;
} | null {
  const { rule, party, normalizedCost, explicitVariantCode, activity, rawPrompt } = params;
  if (!party.isPartyComplete) return null;

  // 1. Check explicit variants first (ROUTE_TICKET, AREA_TICKET, or multi-option SINGLE_POI)
  const variants = buildEffectiveVariantsForRule(rule);
  if (variants.length > 0 && (rule.ticketVariants?.length || rule.pricingMode === 'ROUTE_TICKET' || rule.pricingMode === 'AREA_TICKET')) {
    const costMatchingVariants: Array<{
      variant: VerifiedTicketVariantRule;
      perTierUnits: Array<{ cat: TravelerAudienceCategory; count: number; unit: number }>;
    }> = [];

    for (const v of variants) {
      if (
        explicitVariantCode &&
        !explicitVariantCode.endsWith('_UNSPECIFIED_SCOPE') &&
        v.code !== explicitVariantCode
      ) {
        continue;
      }
      const calc = computeVariantPartyMatch(v, party.tierCounts);
      if (calc && calc.total === normalizedCost) {
        costMatchingVariants.push({ variant: v, perTierUnits: calc.perTierUnits });
      }
    }

    if (costMatchingVariants.length === 0) return null;

    let selected = costMatchingVariants[0];
    if (explicitVariantCode && explicitVariantCode.endsWith('_UNSPECIFIED_SCOPE')) {
      selected = {
        variant: {
          ...selected.variant,
          code: explicitVariantCode,
          coveredPlaceIds: [rule.placeId],
        },
        perTierUnits: selected.perTierUnits,
      };
    } else if (costMatchingVariants.length > 1) {
      // Disambiguate ONLY from structured `activity` or user `rawPrompt` (NEVER AI `notes`!)
      const actFold = foldVi(activity);
      const promptFold = foldVi(rawPrompt);
      const byAct = costMatchingVariants.filter(
        (cand) =>
          cand.variant.routeCuesFold &&
          cand.variant.routeCuesFold.some((cue) => actFold.includes(cue)),
      );
      const byPrompt =
        byAct.length > 0
          ? byAct
          : costMatchingVariants.filter(
              (cand) =>
                cand.variant.routeCuesFold &&
                cand.variant.routeCuesFold.some((cue) => promptFold.includes(cue)),
            );

      if (byPrompt.length === 1) {
        selected = byPrompt[0];
      } else {
        const candidatePool = byPrompt.length > 1 ? byPrompt : costMatchingVariants;
        const distinctCoverages = new Set(
          candidatePool.map((c) => [...c.variant.coveredPlaceIds].sort().join(',')),
        );
        if (distinctCoverages.size === 1) {
          selected = candidatePool[0];
        } else {
          // Route scope is ambiguous (e.g. 250k at Vịnh Hạ Long without Tuyến 1 vs Tuyến 2 cue):
          // Verify the Vịnh Hạ Long ticket itself, but restrict coverage to `rule.placeId` ONLY!
          selected = {
            variant: {
              ...candidatePool[0].variant,
              code: `${candidatePool[0].variant.code}_UNSPECIFIED_SCOPE`,
              coveredPlaceIds: [rule.placeId],
            },
            perTierUnits: candidatePool[0].perTierUnits,
          };
        }
      }
    } else if (costMatchingVariants.length === 1) {
      // Even when 1 variant matches cost, verify there is no conflicting route cue in `activity` (e.g. Tuyến 2 with 400k)
      const actFold = foldVi(activity);
      const conflictingVariantCue = (rule.ticketVariants ?? []).some(
        (otherV) =>
          otherV.code !== selected.variant.code &&
          otherV.routeCuesFold &&
          otherV.routeCuesFold.some((cue) => actFold.includes(cue)) &&
          !(selected.variant.routeCuesFold ?? []).some((cue) => actFold.includes(cue)),
      );
      if (conflictingVariantCue) {
        return null;
      }
    }

    const vCodeForTag =
      rule.pricingMode === 'ROUTE_TICKET' || rule.pricingMode === 'AREA_TICKET'
        ? selected.variant.code
        : null;
    const body = formatVerifiedPartyBreakdownBody(
      selected.perTierUnits,
      normalizedCost,
      vCodeForTag,
    );
    return {
      matchedVariant: selected.variant,
      provenanceNoteTag: `[Nguồn giá đã xác minh: ${body}]`,
    };
  }

  // 2. Standard SINGLE_POI exact multi-tier or single-tier match
  const singleMatch = computeSingleOptionPartyMatch(rule, party.tierCounts);
  if (singleMatch && singleMatch.total === normalizedCost) {
    const body = formatVerifiedPartyBreakdownBody(singleMatch.perTierUnits, normalizedCost, null);
    return {
      matchedVariant: null,
      provenanceNoteTag: `[Nguồn giá đã xác minh: ${body}]`,
    };
  }

  // Fallback for multi-price SINGLE_POI with homogeneous audience
  if (party.audience && rule.audienceUnitPrices?.[party.audience]) {
    const matchedUnit = rule.audienceUnitPrices[party.audience]!.find(
      (u) => u * party.partySize === normalizedCost,
    );
    if (matchedUnit !== undefined) {
      const body = formatVerifiedPartyBreakdownBody(
        [{ cat: party.audience, count: party.partySize, unit: matchedUnit }],
        normalizedCost,
        null,
      );
      return {
        matchedVariant: null,
        provenanceNoteTag: `[Nguồn giá đã xác minh: ${body}]`,
      };
    }
  }

  return null;
}

function parseSavedVerifiedMarkerForPrimaryTicket(notes: string | null | undefined): {
  partyContext: ParsedAudienceContext;
  explicitVariantCode: string | null;
} | null {
  if (!notes || typeof notes !== 'string') return null;
  const m = notes.match(VERIFIED_NOTE_MARKER_RE);
  if (!m) return null;
  let body = m[1].trim();
  const lower = body.toLowerCase();

  // Secondary `0đ` markers NEVER establish a primary paid ticket!
  if (
    lower.includes('đã gồm trong vé tuyến') ||
    lower.includes('cùng lượt tham quan') ||
    lower.includes('vé tham quan trong ngày') ||
    lower.includes('tái vào cửa') ||
    lower === 'miễn phí 0đ'
  ) {
    return null;
  }

  let explicitVariantCode: string | null = null;
  const codeMatch = body.match(/^mã_vé=([A-Za-z0-9_]+)\s*\|\s*(.+)$/i);
  if (codeMatch) {
    explicitVariantCode = codeMatch[1].trim();
    body = codeMatch[2].trim();
  }

  // Strip `× <price>đ/lượt` and `= <total>đ` so `parseSingleTextParty` reads exact tier counts cleanly
  const cleanedPartyExpr = body
    .replace(/×\s*[\d.]+\s*đ(?:\s*\/\s*lượt)?(?:\s*\(miễn\s*phí\))?/giu, '')
    .replace(/=\s*[\d.]+\s*đ/giu, '')
    .trim();

  const partyContext = parseSingleTextParty(cleanedPartyExpr, null);
  if (!partyContext.isPartyComplete) return null;
  return { partyContext, explicitVariantCode };
}

export function stripVerifiedProvenanceMarkers(
  existingNotes: string | null | undefined,
): string {
  if (typeof existingNotes !== 'string') return '';
  return existingNotes
    .replace(/\s*\[Nguồn giá đã xác minh:\s*[^\]]+\]/gi, '')
    .trim();
}

export function stripSystemProvenanceMarkers(
  existingNotes: string | null | undefined,
): string {
  if (typeof existingNotes !== 'string') return '';
  return existingNotes.replace(ALL_SYSTEM_MARKERS_GLOBAL_RE, '').trim();
}

export function attachVerifiedProvenanceNote(
  existingNotes: string | null | undefined,
  provenanceNoteTag: string | null,
): string | undefined {
  // Always strip any AI-fabricated system markers first so AI notes only serve as plain explanation!
  const cleanBase = stripSystemProvenanceMarkers(existingNotes);
  if (!provenanceNoteTag) {
    return cleanBase.length > 0 ? cleanBase : undefined;
  }
  return cleanBase.length > 0 ? `${cleanBase} ${provenanceNoteTag}` : provenanceNoteTag;
}

/**
 * Unified day-level cost provenance classifier shared 100% between Preview (`POST /trips/:id/ai-plan`)
 * and Saved reopen (`GET /trips/:id`), guaranteeing synchronized route-ticket coverage, per-entry
 * visit continuity, and mixed-group validation without trusting AI-generated `notes`.
 */
export function classifyItineraryDayItemsCostProvenance(params: {
  mode: 'PREVIEW' | 'SAVED';
  items: ReadonlyArray<DayCostClassificationItemInput>;
  previewAudienceContext?: ParsedAudienceContext;
  rawPrompt?: string | null;
}): ClassifiedCostItemResult[] {
  const { mode, items, previewAudienceContext, rawPrompt } = params;
  if (!items || items.length === 0) return [];

  // Pass 1: Identify valid verified ROUTE_TICKET / AREA_TICKET purchases in this day's itinerary
  const verifiedRoutePurchases = new Map<
    number,
    {
      variant: VerifiedTicketVariantRule;
      result: ClassifiedCostItemResult;
    }
  >();
  const activeRouteVariants: Array<{
    itemIndex: number;
    variant: VerifiedTicketVariantRule;
  }> = [];

  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    if (it.estimatedCost === null || it.estimatedCost === undefined || !Number.isFinite(it.estimatedCost)) {
      continue;
    }
    const normalizedCost = Math.max(0, Math.trunc(it.estimatedCost));
    const placeId = typeof it.resolvedPlaceId === 'string' ? it.resolvedPlaceId.trim() : '';
    if (!placeId) continue;

    const rule = resolvePlacePricingRule(placeId, it.placeSources);
    if (
      !rule ||
      !rule.isVerifiedPrice ||
      !rule.sourceUrl ||
      (rule.pricingMode !== 'ROUTE_TICKET' && rule.pricingMode !== 'AREA_TICKET')
    ) {
      continue;
    }

    // If an earlier verified route ticket in this day ALREADY covers this stop, a second paid charge is NOT verified!
    if (
      normalizedCost > 0 &&
      activeRouteVariants.some((v) => v.variant.coveredPlaceIds.includes(placeId))
    ) {
      continue;
    }

    let itemParty: ParsedAudienceContext | null = null;
    let explicitVariantCode: string | null = null;
    if (mode === 'PREVIEW') {
      itemParty = previewAudienceContext ?? null;
    } else {
      const parsedMarker = parseSavedVerifiedMarkerForPrimaryTicket(it.notes);
      if (parsedMarker) {
        itemParty = parsedMarker.partyContext;
        explicitVariantCode = parsedMarker.explicitVariantCode;
      }
    }
    if (!itemParty || !itemParty.isPartyComplete) continue;

    // A `0đ` item on a ROUTE_TICKET is only a primary ticket purchase if every tier in the party has unit price `0` (e.g. `infant_free`)
    const matched = matchPaidTicketAgainstRule({
      rule,
      party: itemParty,
      normalizedCost,
      explicitVariantCode,
      activity: it.activity,
      rawPrompt: mode === 'PREVIEW' ? rawPrompt : null,
    });
    if (matched && matched.matchedVariant) {
      const res: ClassifiedCostItemResult = {
        costStatus: 'VERIFIED',
        costBadgeVi: normalizedCost === 0 ? 'Miễn phí · Đã xác minh' : 'Đã xác minh',
        isVerifiedFree: normalizedCost === 0,
        costSourceVerified: true,
        verifiedSourceUrl: rule.sourceUrl,
        provenanceNoteTag: mode === 'PREVIEW' ? matched.provenanceNoteTag : null,
      };
      verifiedRoutePurchases.set(i, { variant: matched.matchedVariant, result: res });
      activeRouteVariants.push({ itemIndex: i, variant: matched.matchedVariant });
    }
  }

  // Custom `ticketGroupId` coverage support for custom `_verified_pricing` test rules
  const activeCustomGroupIds = new Set<string>();
  for (const vp of activeRouteVariants) {
    if (vp.variant.code && !vp.variant.code.endsWith('_UNSPECIFIED_SCOPE')) {
      activeCustomGroupIds.add(vp.variant.code);
    }
  }

  // Pass 2: Sequential classification (continuous visit vs re-entry for SINGLE_POI + covered stops for ROUTE_TICKET)
  let activeContinuousSinglePoi: { placeId: string; lastEndMin: number | null } | null = null;
  const leftSinglePoisInDay = new Set<string>();
  const results: ClassifiedCostItemResult[] = [];

  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    const placeId = typeof it.resolvedPlaceId === 'string' ? it.resolvedPlaceId.trim() : '';
    const rule = placeId ? resolvePlacePricingRule(placeId, it.placeSources) : null;

    if (
      activeContinuousSinglePoi &&
      (!placeId || placeId !== activeContinuousSinglePoi.placeId)
    ) {
      leftSinglePoisInDay.add(activeContinuousSinglePoi.placeId);
      activeContinuousSinglePoi = null;
    }

    const startMin = parseHhmmMinutes(it.startTime);
    const endMin = parseHhmmMinutes(it.endTime);

    // Unknown (`null`) cost handling
    if (it.estimatedCost === null || it.estimatedCost === undefined || !Number.isFinite(it.estimatedCost)) {
      let noteTag: string | null = null;
      if (
        rule &&
        rule.pricingMode === 'SINGLE_POI' &&
        leftSinglePoisInDay.has(placeId) &&
        (rule.reentryPolicy ?? 'UNKNOWN') === 'UNKNOWN'
      ) {
        noteTag =
          '[Chưa xác minh điều kiện tái vào cửa: vé tính theo lượt, chưa có dữ liệu xác nhận miễn phí khi quay lại sau khi rời điểm]';
      } else if (
        mode === 'PREVIEW' &&
        rule &&
        rule.isVerifiedPrice &&
        rule.pricingMode !== 'FREE' &&
        previewAudienceContext &&
        !previewAudienceContext.isPartyComplete &&
        previewAudienceContext.insufficientBasisReasonVi
      ) {
        noteTag = `[Chưa đủ căn cứ xác minh giá vé: ${previewAudienceContext.insufficientBasisReasonVi}]`;
      }
      results.push({
        costStatus: 'UNKNOWN',
        costBadgeVi: 'Chưa biết giá',
        isVerifiedFree: false,
        costSourceVerified: false,
        verifiedSourceUrl: null,
        provenanceNoteTag: mode === 'PREVIEW' ? noteTag : null,
      });
      continue;
    }

    const normalizedCost = Math.max(0, Math.trunc(it.estimatedCost));
    if (!placeId || !rule || !rule.isVerifiedPrice || !rule.sourceUrl) {
      results.push({
        costStatus: 'ESTIMATED',
        costBadgeVi: 'Tạm tính',
        isVerifiedFree: false,
        costSourceVerified: false,
        verifiedSourceUrl: null,
        provenanceNoteTag: null,
      });
      continue;
    }

    // Universal FREE POI
    if (rule.pricingMode === 'FREE') {
      if (normalizedCost === 0) {
        results.push({
          costStatus: 'VERIFIED',
          costBadgeVi: 'Miễn phí · Đã xác minh',
          isVerifiedFree: true,
          costSourceVerified: true,
          verifiedSourceUrl: rule.sourceUrl,
          provenanceNoteTag: mode === 'PREVIEW' ? '[Nguồn giá đã xác minh: Miễn phí 0đ]' : null,
        });
      } else {
        results.push({
          costStatus: 'ESTIMATED',
          costBadgeVi: 'Tạm tính',
          isVerifiedFree: false,
          costSourceVerified: false,
          verifiedSourceUrl: null,
          provenanceNoteTag: null,
        });
      }
      continue;
    }

    // ROUTE_TICKET / AREA_TICKET
    if (rule.pricingMode === 'ROUTE_TICKET' || rule.pricingMode === 'AREA_TICKET') {
      const primaryPurchase = verifiedRoutePurchases.get(i);
      if (primaryPurchase) {
        results.push(primaryPurchase.result);
        continue;
      }

      if (normalizedCost === 0) {
        const coveringPurchase = activeRouteVariants.find(
          (vp) =>
            vp.itemIndex !== i &&
            (vp.variant.coveredPlaceIds.includes(placeId) ||
              Boolean(rule.ticketGroupId && activeCustomGroupIds.has(rule.ticketGroupId))),
        );
        if (coveringPurchase) {
          results.push({
            costStatus: 'VERIFIED',
            costBadgeVi: 'Đã gồm trong vé tuyến · Đã xác minh',
            isVerifiedFree: true,
            costSourceVerified: true,
            verifiedSourceUrl: rule.sourceUrl,
            provenanceNoteTag:
              mode === 'PREVIEW'
                ? `[Nguồn giá đã xác minh: Đã gồm trong vé tuyến ${coveringPurchase.variant.code} (0đ)]`
                : null,
          });
          continue;
        }
      }

      let missingTag: string | null = null;
      if (
        mode === 'PREVIEW' &&
        previewAudienceContext &&
        !previewAudienceContext.isPartyComplete &&
        previewAudienceContext.insufficientBasisReasonVi
      ) {
        missingTag = `[Chưa đủ căn cứ xác minh giá vé: ${previewAudienceContext.insufficientBasisReasonVi}]`;
      }
      results.push({
        costStatus: 'ESTIMATED',
        costBadgeVi: 'Tạm tính',
        isVerifiedFree: false,
        costSourceVerified: false,
        verifiedSourceUrl: null,
        provenanceNoteTag: missingTag,
      });
      continue;
    }

    // SINGLE_POI: check continuous same-visit first, then post-exit re-entry policy, then primary admission
    if (activeContinuousSinglePoi && activeContinuousSinglePoi.placeId === placeId) {
      if (isSameContinuousVisitSlot(rule, activeContinuousSinglePoi.lastEndMin, startMin)) {
        if (normalizedCost === 0) {
          if (endMin !== null) {
            activeContinuousSinglePoi.lastEndMin = endMin;
          }
          results.push({
            costStatus: 'VERIFIED',
            costBadgeVi: 'Cùng lượt tham quan · Đã xác minh',
            isVerifiedFree: true,
            costSourceVerified: true,
            verifiedSourceUrl: rule.sourceUrl,
            provenanceNoteTag:
              mode === 'PREVIEW'
                ? '[Nguồn giá đã xác minh: Cùng lượt tham quan (0đ)]'
                : null,
          });
          continue;
        }
        results.push({
          costStatus: 'ESTIMATED',
          costBadgeVi: 'Tạm tính',
          isVerifiedFree: false,
          costSourceVerified: false,
          verifiedSourceUrl: null,
          provenanceNoteTag: null,
        });
        continue;
      }
      // Midday closure or >90m gap ended the continuous visit
      leftSinglePoisInDay.add(placeId);
      activeContinuousSinglePoi = null;
    }

    if (leftSinglePoisInDay.has(placeId)) {
      const reentry = rule.reentryPolicy ?? 'UNKNOWN';
      if (reentry === 'ALLOWED_SAME_DAY') {
        if (normalizedCost === 0) {
          activeContinuousSinglePoi = { placeId, lastEndMin: endMin };
          results.push({
            costStatus: 'VERIFIED',
            costBadgeVi: 'Tái vào cửa hợp lệ · Đã xác minh',
            isVerifiedFree: true,
            costSourceVerified: true,
            verifiedSourceUrl: rule.sourceUrl,
            provenanceNoteTag:
              mode === 'PREVIEW'
                ? '[Nguồn giá đã xác minh: Tái vào cửa trong ngày (0đ)]'
                : null,
          });
          continue;
        }
        results.push({
          costStatus: 'ESTIMATED',
          costBadgeVi: 'Tạm tính',
          isVerifiedFree: false,
          costSourceVerified: false,
          verifiedSourceUrl: null,
          provenanceNoteTag: null,
        });
        continue;
      }

      if (reentry === 'UNKNOWN') {
        results.push({
          costStatus: 'ESTIMATED',
          costBadgeVi: 'Tạm tính',
          isVerifiedFree: false,
          costSourceVerified: false,
          verifiedSourceUrl: null,
          provenanceNoteTag:
            mode === 'PREVIEW'
              ? '[Chưa xác minh điều kiện tái vào cửa: vé tính theo lượt, chưa có dữ liệu xác nhận miễn phí khi quay lại sau khi rời điểm]'
              : null,
        });
        continue;
      }
      // `CHARGE_PER_ENTRY` falls through to require a full verified entry ticket again
    }

    let itemParty: ParsedAudienceContext | null = null;
    if (mode === 'PREVIEW') {
      itemParty = previewAudienceContext ?? null;
    } else {
      const parsedMarker = parseSavedVerifiedMarkerForPrimaryTicket(it.notes);
      itemParty = parsedMarker ? parsedMarker.partyContext : null;
    }

    if (!itemParty || !itemParty.isPartyComplete) {
      const missingTag =
        mode === 'PREVIEW' &&
        itemParty &&
        itemParty.insufficientBasisReasonVi
          ? `[Chưa đủ căn cứ xác minh giá vé: ${itemParty.insufficientBasisReasonVi}]`
          : null;
      results.push({
        costStatus: 'ESTIMATED',
        costBadgeVi: 'Tạm tính',
        isVerifiedFree: false,
        costSourceVerified: false,
        verifiedSourceUrl: null,
        provenanceNoteTag: missingTag,
      });
      continue;
    }

    const matchedSingle = matchPaidTicketAgainstRule({
      rule,
      party: itemParty,
      normalizedCost,
      activity: it.activity,
      rawPrompt: mode === 'PREVIEW' ? rawPrompt : null,
    });
    if (matchedSingle) {
      activeContinuousSinglePoi = { placeId, lastEndMin: endMin };
      results.push({
        costStatus: 'VERIFIED',
        costBadgeVi: normalizedCost === 0 ? 'Miễn phí · Đã xác minh' : 'Đã xác minh',
        isVerifiedFree: normalizedCost === 0,
        costSourceVerified: true,
        verifiedSourceUrl: rule.sourceUrl,
        provenanceNoteTag: mode === 'PREVIEW' ? matchedSingle.provenanceNoteTag : null,
      });
    } else {
      results.push({
        costStatus: 'ESTIMATED',
        costBadgeVi: 'Tạm tính',
        isVerifiedFree: false,
        costSourceVerified: false,
        verifiedSourceUrl: null,
        provenanceNoteTag: null,
      });
    }
  }

  return results;
}

/**
 * Single-item Preview wrapper preserved for unit-test compatibility.
 */
export function classifyPreviewItemCostProvenance(params: {
  estimatedCost: number | null;
  resolvedPlaceId: string | null;
  placeSources?: ReadonlyArray<PlaceProvenanceSourceRow> | null;
  audienceContext: ParsedAudienceContext;
  activity?: string | null;
  rawPrompt?: string | null;
}): ClassifiedCostItemResult {
  return classifyItineraryDayItemsCostProvenance({
    mode: 'PREVIEW',
    items: [
      {
        estimatedCost: params.estimatedCost,
        resolvedPlaceId: params.resolvedPlaceId,
        placeSources: params.placeSources,
        activity: params.activity,
      },
    ],
    previewAudienceContext: params.audienceContext,
    rawPrompt: params.rawPrompt,
  })[0];
}

/**
 * Single-item Saved wrapper preserved for unit-test compatibility.
 */
export function classifySavedItemCostProvenance(params: {
  estimatedCost: number | null | undefined;
  placeId: string | null | undefined;
  notes: string | null | undefined;
  activity?: string | null;
  placeSources?: ReadonlyArray<PlaceProvenanceSourceRow> | null;
}): ClassifiedCostItemResult {
  return classifyItineraryDayItemsCostProvenance({
    mode: 'SAVED',
    items: [
      {
        estimatedCost: params.estimatedCost,
        resolvedPlaceId: params.placeId,
        notes: params.notes,
        activity: params.activity,
        placeSources: params.placeSources,
      },
    ],
  })[0];
}

/**
 * Formats the C4 provenance budget summary line using middle-dot (` · `) separators.
 */
export function formatCostProvenanceSummaryVi(
  breakdown: CostProvenanceBreakdown,
  options?: {
    totalBudget?: number | null;
    isOverBudget?: boolean;
    knownCostTotal?: number;
  },
): string {
  const segments: string[] = [];

  if (breakdown.verifiedPlaceCostItemCount > 0) {
    if (
      breakdown.verifiedPlaceCostTotal === 0 &&
      breakdown.verifiedFreeItemCount > 0
    ) {
      segments.push('Đã xác minh 0đ (miễn phí)');
    } else {
      segments.push(
        `Đã xác minh ${formatDotVnd(breakdown.verifiedPlaceCostTotal)}đ`,
      );
    }
  }

  if (breakdown.unverifiedAiEstimatedItemCount > 0) {
    segments.push(
      `Tạm tính ${formatDotVnd(breakdown.unverifiedAiEstimatedCostTotal)}đ`,
    );
  }

  if (breakdown.unknownCostItemCount > 0) {
    segments.push(`${breakdown.unknownCostItemCount} khoản chưa biết giá`);
  }

  if (segments.length === 0) {
    return 'Chưa có thông tin chi phí';
  }

  let line = segments.join(' · ');
  const totalBudget = options?.totalBudget;
  const knownTotal =
    options?.knownCostTotal ??
    breakdown.verifiedPlaceCostTotal + breakdown.unverifiedAiEstimatedCostTotal;

  if (
    options?.isOverBudget &&
    typeof totalBudget === 'number' &&
    totalBudget > 0 &&
    knownTotal > totalBudget
  ) {
    const minOverrun = knownTotal - totalBudget;
    const prefix = breakdown.unknownCostItemCount > 0 ? 'ít nhất ' : '';
    line += ` (vượt ngân sách ${prefix}${formatDotVnd(minOverrun)}đ)`;
  }

  return line;
}
