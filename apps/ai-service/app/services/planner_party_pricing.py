"""Deterministic Lô 1 mixed-party ticket pricing, per-entry visit continuity, and route-ticket coverage for AI Trip Planner."""

from __future__ import annotations

from dataclasses import dataclass, field
import re
import unicodedata
from typing import Dict, List, Optional, Sequence, Set, Tuple

from app.services.lo1_poi_provenance import CURATED_LO1_POI_PROVENANCE

CANONICAL_AUDIENCE_ORDER: Tuple[str, ...] = (
    "adult",
    "resident_danang",
    "student",
    "child",
    "senior",
    "infant_free",
)

AUDIENCE_LABELS_VI: Dict[str, str] = {
    "adult": "người lớn",
    "resident_danang": "thường trú Đà Nẵng",
    "student": "sinh viên",
    "child": "trẻ em/học sinh",
    "senior": "người cao tuổi",
    "infant_free": "trẻ nhỏ miễn phí",
}


def _fold_vi(text: str) -> str:
    norm = unicodedata.normalize("NFD", text or "")
    stripped = "".join(ch for ch in norm if unicodedata.category(ch) != "Mn")
    stripped = stripped.replace("đ", "d").replace("Đ", "d").lower()
    return re.sub(r"\s+", " ", stripped).strip()


@dataclass(frozen=True)
class PlannerTicketVariant:
    code: str
    label_vi: str
    audience_unit_prices: Dict[str, int]
    covered_place_ids: Tuple[str, ...]
    route_cues_fold: Tuple[str, ...] = ()


@dataclass(frozen=True)
class PlannerTicketRule:
    place_id: str
    canonical_name: str
    city_fold: str
    pricing_mode: str  # SINGLE_POI | FREE | ROUTE_TICKET | AREA_TICKET | UNVERIFIED
    is_verified_price: bool
    audience_unit_prices: Optional[Dict[str, Tuple[int, ...]]] = None
    ticket_variants: Tuple[PlannerTicketVariant, ...] = ()
    reentry_policy: str = "UNKNOWN"  # ALLOWED_SAME_DAY | CHARGE_PER_ENTRY | UNKNOWN
    midday_closure_window: Optional[Tuple[int, int]] = None  # e.g. (720, 780) for 12:00-13:00
    aliases_fold: Tuple[str, ...] = ()


_VHL_BAY_ID = "ade2140c-7945-4044-b99a-b1a028edce9e"
_THIEN_CUNG_ID = "9a979427-a0bb-421d-b75f-2a6ee79b120b"
_DAU_GO_ID = "9fbcb0b4-27bc-4482-a8e3-8be6e3c72677"
_NGU_HANH_SON_ID = "6f758ad7-5685-57b5-9913-d28e15bdb7c5"
_LINH_UNG_NHS_ID = "5fc0994a-e578-4a25-b375-7f079e6dc3ba"

_HALONG_BAY_VARIANTS: Tuple[PlannerTicketVariant, ...] = (
    PlannerTicketVariant(
        code="VHL1",
        label_vi="Tuyến VHL1",
        audience_unit_prices={"adult": 250000, "senior": 125000, "child": 200000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 1", "vhl1", "tuyen so 1"),
    ),
    PlannerTicketVariant(
        code="VHL5",
        label_vi="Tuyến VHL5",
        audience_unit_prices={"adult": 250000, "senior": 125000, "child": 200000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 5", "vhl5", "tuyen so 5", "soi sim"),
    ),
    PlannerTicketVariant(
        code="VHL2",
        label_vi="Tuyến VHL2",
        audience_unit_prices={"adult": 250000, "senior": 125000, "child": 200000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
        route_cues_fold=("tuyen 2", "vhl2", "tuyen so 2", "sung sot", "ti top", "titop", "hang luon"),
    ),
    PlannerTicketVariant(
        code="VHL3",
        label_vi="Tuyến VHL3",
        audience_unit_prices={"adult": 200000, "senior": 100000, "child": 160000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
        route_cues_fold=("tuyen 3", "vhl3", "tuyen so 3", "cua van", "ba ham", "tien ong"),
    ),
    PlannerTicketVariant(
        code="VHL4",
        label_vi="Tuyến VHL4",
        audience_unit_prices={"adult": 200000, "senior": 100000, "child": 160000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
        route_cues_fold=("tuyen 4", "vhl4", "tuyen so 4", "vung vieng", "hang co", "hang thay"),
    ),
    PlannerTicketVariant(
        code="VHL7",
        label_vi="Tuyến VHL7",
        audience_unit_prices={"adult": 600000, "senior": 300000, "child": 480000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 7", "vhl7", "tuyen so 7"),
    ),
    PlannerTicketVariant(
        code="VHL_BEACH",
        label_vi="Tuyến ven bờ",
        audience_unit_prices={"adult": 70000, "senior": 35000, "child": 56000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
        route_cues_fold=("ven bo", "bai tam"),
    ),
    PlannerTicketVariant(
        code="VHL_NEARSHORE",
        label_vi="Tuyến 150k",
        audience_unit_prices={"adult": 150000, "senior": 75000, "child": 120000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
    ),
    PlannerTicketVariant(
        code="VHL_OVERNIGHT_500",
        label_vi="Lưu trú đêm 500k",
        audience_unit_prices={"adult": 500000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
    ),
    PlannerTicketVariant(
        code="VHL_OVERNIGHT_550",
        label_vi="Lưu trú đêm 550k",
        audience_unit_prices={"adult": 550000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
    ),
    PlannerTicketVariant(
        code="VHL_OVERNIGHT_650",
        label_vi="Lưu trú đêm 650k",
        audience_unit_prices={"adult": 650000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
    ),
    PlannerTicketVariant(
        code="VHL_OVERNIGHT_750",
        label_vi="Lưu trú đêm 750k",
        audience_unit_prices={"adult": 750000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID,),
    ),
)

_CAVE_VHL1_VARIANTS: Tuple[PlannerTicketVariant, ...] = (
    PlannerTicketVariant(
        code="VHL1",
        label_vi="Tuyến VHL1",
        audience_unit_prices={"adult": 250000, "senior": 125000, "child": 200000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 1", "vhl1", "tuyen so 1"),
    ),
    PlannerTicketVariant(
        code="VHL5",
        label_vi="Tuyến VHL5",
        audience_unit_prices={"adult": 250000, "senior": 125000, "child": 200000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 5", "vhl5", "tuyen so 5", "soi sim"),
    ),
    PlannerTicketVariant(
        code="VHL7",
        label_vi="Tuyến VHL7",
        audience_unit_prices={"adult": 600000, "senior": 300000, "child": 480000, "infant_free": 0},
        covered_place_ids=(_VHL_BAY_ID, _THIEN_CUNG_ID, _DAU_GO_ID),
        route_cues_fold=("tuyen 7", "vhl7", "tuyen so 7"),
    ),
)

_NGU_HANH_SON_VARIANTS: Tuple[PlannerTicketVariant, ...] = (
    PlannerTicketVariant(
        code="NHS_THUY_SON",
        label_vi="Khu Ngọn Thủy Sơn",
        audience_unit_prices={"adult": 40000, "student": 10000, "child": 10000, "infant_free": 0},
        covered_place_ids=(_NGU_HANH_SON_ID, _LINH_UNG_NHS_ID),
        route_cues_fold=("thuy son", "linh ung", "non nuoc", "huyen khong"),
    ),
    PlannerTicketVariant(
        code="NHS_AM_PHU",
        label_vi="Động Âm Phủ",
        audience_unit_prices={"adult": 20000, "student": 7000, "child": 7000, "infant_free": 0},
        covered_place_ids=(_NGU_HANH_SON_ID,),
        route_cues_fold=("am phu", "dong am phu"),
    ),
    PlannerTicketVariant(
        code="NHS_COMBO",
        label_vi="Combo Thủy Sơn + Động Âm Phủ",
        audience_unit_prices={"adult": 60000, "student": 17000, "child": 17000, "infant_free": 0},
        covered_place_ids=(_NGU_HANH_SON_ID, _LINH_UNG_NHS_ID),
        route_cues_fold=("combo", "thuy son va dong am phu"),
    ),
)

LO1_PLANNER_TICKET_RULES: Tuple[PlannerTicketRule, ...] = (
    PlannerTicketRule(
        place_id="8f2b5a69-1293-4efe-8fc5-3a74193edd0f",
        canonical_name="Bảo tàng Quảng Ninh",
        city_fold="ha long",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        reentry_policy="UNKNOWN",
        midday_closure_window=(12 * 60, 13 * 60),
        audience_unit_prices={
            "adult": (40000,),
            "student": (20000,),
            "child": (10000,),
            "infant_free": (0,),
        },
        aliases_fold=(
            "bao tang quang ninh",
            "bao tang thu vien quang ninh",
            "bao tang ha long",
        ),
    ),
    PlannerTicketRule(
        place_id="65562a67-84ff-44a0-990d-31917a2a9bd0",
        canonical_name="Tháp Đồng Hồ",
        city_fold="ha long",
        pricing_mode="UNVERIFIED",
        is_verified_price=False,
        aliases_fold=("thap dong ho", "thap dong ho ha long", "cot dong ho ha long"),
    ),
    PlannerTicketRule(
        place_id=_VHL_BAY_ID,
        canonical_name="Vịnh Hạ Long",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_variants=_HALONG_BAY_VARIANTS,
        audience_unit_prices={
            "adult": (250000, 200000, 150000, 600000, 70000, 550000, 750000, 500000, 650000),
            "senior": (125000, 100000, 75000, 300000, 35000),
            "child": (200000, 160000, 120000, 480000, 56000),
            "infant_free": (0,),
        },
        aliases_fold=("vinh ha long",),
    ),
    PlannerTicketRule(
        place_id=_THIEN_CUNG_ID,
        canonical_name="Động Thiên Cung",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_variants=_CAVE_VHL1_VARIANTS,
        audience_unit_prices={
            "adult": (250000, 600000),
            "senior": (125000, 300000),
            "child": (200000, 480000),
            "infant_free": (0,),
        },
        aliases_fold=("dong thien cung",),
    ),
    PlannerTicketRule(
        place_id=_DAU_GO_ID,
        canonical_name="Hang Đầu Gỗ",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_variants=_CAVE_VHL1_VARIANTS,
        audience_unit_prices={
            "adult": (250000, 600000),
            "senior": (125000, 300000),
            "child": (200000, 480000),
            "infant_free": (0,),
        },
        aliases_fold=("hang dau go",),
    ),
    PlannerTicketRule(
        place_id="1a95430d-289d-4663-91b8-ae64ede4f9a4",
        canonical_name="Sunworld",
        city_fold="ha long",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        reentry_policy="UNKNOWN",
        audience_unit_prices={
            "adult": (380000, 369000),
            "child": (280000, 272000),
            "infant_free": (0,),
        },
        ticket_variants=(
            PlannerTicketVariant(
                code="SUNWORLD_HL_COUNTER",
                label_vi="Vé tại quầy",
                audience_unit_prices={"adult": 380000, "child": 280000, "infant_free": 0},
                covered_place_ids=("1a95430d-289d-4663-91b8-ae64ede4f9a4",),
            ),
            PlannerTicketVariant(
                code="SUNWORLD_HL_ONLINE",
                label_vi="Vé online",
                audience_unit_prices={"adult": 369000, "child": 272000, "infant_free": 0},
                covered_place_ids=("1a95430d-289d-4663-91b8-ae64ede4f9a4",),
                route_cues_fold=("online", "truc tuyen"),
            ),
        ),
        aliases_fold=("sunworld", "sun world ha long", "sun world halong"),
    ),
    PlannerTicketRule(
        place_id="871a6ee7-1d46-49bb-957a-ff50260b1f3b",
        canonical_name="Ha Long International Cruise Port",
        city_fold="ha long",
        pricing_mode="UNVERIFIED",
        is_verified_price=False,
        aliases_fold=(
            "ha long international cruise port",
            "cang tau khach quoc te ha long",
        ),
    ),
    PlannerTicketRule(
        place_id="6215446b-2fdd-4014-aacf-23de6e45e264",
        canonical_name="Chợ Hạ Long II",
        city_fold="ha long",
        pricing_mode="UNVERIFIED",
        is_verified_price=False,
        aliases_fold=("cho ha long ii", "cho ha long 2"),
    ),
    PlannerTicketRule(
        place_id="9974ff88-5418-5867-ae49-1b72e0f0861f",
        canonical_name="Cầu Rồng",
        city_fold="da nang",
        pricing_mode="FREE",
        is_verified_price=True,
        aliases_fold=("cau rong",),
    ),
    PlannerTicketRule(
        place_id="2f202acf-c2bb-526a-9803-aaca142ffdad",
        canonical_name="Bãi biển Mỹ Khê",
        city_fold="da nang",
        pricing_mode="FREE",
        is_verified_price=True,
        aliases_fold=("bai bien my khe", "bien my khe"),
    ),
    PlannerTicketRule(
        place_id=_NGU_HANH_SON_ID,
        canonical_name="Ngũ Hành Sơn",
        city_fold="da nang",
        pricing_mode="AREA_TICKET",
        is_verified_price=True,
        ticket_variants=_NGU_HANH_SON_VARIANTS,
        audience_unit_prices={
            "adult": (40000, 20000, 60000),
            "student": (10000, 7000, 17000),
            "child": (10000, 7000, 17000),
            "infant_free": (0,),
        },
        aliases_fold=("ngu hanh son", "danh thang ngu hanh son"),
    ),
    PlannerTicketRule(
        place_id="a24d48ff-59d6-5e53-af77-36448e60d1cc",
        canonical_name="Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng",
        city_fold="da nang",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        reentry_policy="UNKNOWN",
        audience_unit_prices={
            "adult": (60000,),
            "student": (20000,),
            "resident_danang": (20000,),
            "child": (0,),
            "senior": (0,),
            "infant_free": (0,),
        },
        aliases_fold=(
            "bao tang nghe thuat dieu khac cham da nang",
            "bao tang dieu khac cham da nang",
            "bao tang cham da nang",
            "bao tang cham",
        ),
    ),
    PlannerTicketRule(
        place_id=_LINH_UNG_NHS_ID,
        canonical_name="Chùa Linh Ứng",
        city_fold="da nang",
        pricing_mode="AREA_TICKET",
        is_verified_price=True,
        ticket_variants=(
            PlannerTicketVariant(
                code="NHS_THUY_SON",
                label_vi="Khu Ngọn Thủy Sơn",
                audience_unit_prices={"adult": 40000, "student": 10000, "child": 10000, "infant_free": 0},
                covered_place_ids=(_NGU_HANH_SON_ID, _LINH_UNG_NHS_ID),
                route_cues_fold=("thuy son", "linh ung", "non nuoc"),
            ),
        ),
        audience_unit_prices={
            "adult": (40000,),
            "student": (10000,),
            "child": (10000,),
            "infant_free": (0,),
        },
        aliases_fold=("chua linh ung non nuoc", "chua linh ung ngu hanh son"),
    ),
    PlannerTicketRule(
        place_id="987f490f-b1c7-42cf-b92e-300d57fd8d5f",
        canonical_name="Sun World Bà Nà Hills",
        city_fold="da nang",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        reentry_policy="UNKNOWN",
        audience_unit_prices={
            "adult": (1000000,),
            "resident_danang": (650000,),
            "child": (800000,),
            "senior": (800000,),
            "infant_free": (0,),
        },
        aliases_fold=("sun world ba na hills", "ba na hills", "khu du lich ba na hills"),
    ),
    PlannerTicketRule(
        place_id="cb6cce60-8270-5f43-b9f7-42de2d7d7da3",
        canonical_name="Bảo tàng Đà Nẵng",
        city_fold="da nang",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        reentry_policy="UNKNOWN",
        audience_unit_prices={
            "adult": (50000,),
            "student": (20000,),
            "resident_danang": (20000,),
            "child": (0,),
            "senior": (0,),
            "infant_free": (0,),
        },
        aliases_fold=("bao tang da nang",),
    ),
    PlannerTicketRule(
        place_id="62a874a9-13e2-44d2-95b5-30e980b98965",
        canonical_name="Bánh Xèo Bà Dưỡng",
        city_fold="da nang",
        pricing_mode="UNVERIFIED",
        is_verified_price=False,
        aliases_fold=("banh xeo ba duong",),
    ),
)

_VIET_NUMBER_WORDS: Dict[str, int] = {
    "mười": 10,
    "chín": 9,
    "tám": 8,
    "bảy": 7,
    "sáu": 6,
    "sau": 6,
    "năm": 5,
    "nam": 5,
    "bốn": 4,
    "bon": 4,
    "tư": 4,
    "ba": 3,
    "hai": 2,
    "một": 1,
    "mot": 1,
}
_WORD_NUM_ALT = "|".join(re.escape(k) for k in sorted(_VIET_NUMBER_WORDS.keys(), key=len, reverse=True))
_QTY_GROUP = rf"(?P<qty>\d{{1,2}}|{_WORD_NUM_ALT})"

# Ordered from most-specific phrase to least-specific so spans never overlap
_SPECIFIC_ROLE_REGEXES: Tuple[Tuple[str, re.Pattern[str], re.Pattern[str]], ...] = (
    (
        "resident_danang",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*(?:người\s+|khách\s+|bạn\s+)?thường\s*trú\s*(?:đà\s*nẵng|quảng\s*nam)\b", re.I),
        re.compile(r"\b(?:người\s+|khách\s+)?thường\s*trú\s*(?:đà\s*nẵng|quảng\s*nam)\b", re.I),
    ),
    (
        "infant_free",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*trẻ\s*(?:em\s*|nhỏ\s*)?(?:miễn\s*phí|dưới\s*1[.,]2\s*m|<\s*1[.,]2\s*m|dưới\s*6\s*tuổi|<\s*6\s*tuổi|dưới\s*1\s*m|<\s*1\s*m)\b", re.I),
        re.compile(r"\btrẻ\s*(?:em\s*|nhỏ\s*)?(?:miễn\s*phí|dưới\s*1[.,]2\s*m|<\s*1[.,]2\s*m|dưới\s*6\s*tuổi|<\s*6\s*tuổi|dưới\s*1\s*m|<\s*1\s*m)\b", re.I),
    ),
    (
        "senior",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*(?:người\s*cao\s*tuổi|cụ\s*già)\b", re.I),
        re.compile(r"\b(?:người\s*cao\s*tuổi|cụ\s*già)\b", re.I),
    ),
    (
        "student",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*(?:bạn\s+|người\s+)?(?:sinh\s*viên|học\s*viên)\b", re.I),
        re.compile(r"\b(?:sinh\s*viên|học\s*viên)\b", re.I),
    ),
    (
        "child",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*(?:em\s+|bé\s+)?(?:trẻ\s*em\s*/\s*học\s*sinh|học\s*sinh|trẻ\s*em)\b", re.I),
        re.compile(r"\b(?:trẻ\s*em\s*/\s*học\s*sinh|học\s*sinh|trẻ\s*em)\b", re.I),
    ),
    (
        "adult",
        re.compile(rf"(?<![/\d])\b{_QTY_GROUP}\s*người\s*lớn\b", re.I),
        re.compile(r"\bngười\s*lớn\b", re.I),
    ),
)

_ADDITIVE_GENERIC_RE = re.compile(
    rf"(?:thêm|cùng\s+với|đi\s+cùng|kèm|cộng\s+thêm|\+)\s*{_QTY_GROUP}\s*(?:người|khách|bạn|thành\s*viên)\b",
    re.I,
)
_DECLARED_TOTAL_RE = re.compile(
    rf"(?<![/\d.,₫đ])\b{_QTY_GROUP}\s*(?:người|khách|bạn|thành\s*viên)\b",
    re.I,
)


def _parse_qty_token(raw_qty: str) -> int:
    s = raw_qty.strip().lower()
    if s.isdigit():
        return max(1, int(s))
    return _VIET_NUMBER_WORDS.get(s, 1)


def _format_dot_vnd(amount: int) -> str:
    return f"{max(0, int(amount)):,}".replace(",", ".")


def format_canonical_tier_breakdown(tier_counts: Dict[str, int]) -> str:
    parts: List[str] = []
    for cat in CANONICAL_AUDIENCE_ORDER:
        cnt = tier_counts.get(cat, 0)
        if cnt > 0:
            parts.append(f"{cnt} {AUDIENCE_LABELS_VI[cat]}")
    return " + ".join(parts)


@dataclass(frozen=True)
class PartyComposition:
    total_size: int
    tier_counts: Dict[str, int] = field(default_factory=dict)
    declared_total: Optional[int] = None
    unaccounted_count: int = 0
    has_mismatch: bool = False
    is_fully_specified: bool = False
    has_any_party_mention: bool = False
    canonical_description: Optional[str] = None
    insufficient_basis_reason_vi: Optional[str] = None

    @property
    def single_homogeneous_audience(self) -> Optional[str]:
        if not self.is_fully_specified:
            return None
        non_zero = [cat for cat in CANONICAL_AUDIENCE_ORDER if self.tier_counts.get(cat, 0) > 0]
        return non_zero[0] if len(non_zero) == 1 else None


def parse_party_composition_from_text(
    text: Optional[str],
    explicit_party_size: Optional[int] = None,
) -> PartyComposition:
    """Parse multi-tier party composition deterministically and order-independently."""
    raw = (text or "").strip()
    chars = list(raw.lower())

    def _mask(start: int, end: int) -> None:
        for idx in range(start, end):
            chars[idx] = " "

    raw_counts: Dict[str, int] = {}
    matched_any_quantified_role = False

    # 1. Extract all quantified role mentions without overlapping spans
    for cat, q_re, _ in _SPECIFIC_ROLE_REGEXES:
        cur_str = "".join(chars)
        for m in q_re.finditer(cur_str):
            qty = _parse_qty_token(m.group("qty"))
            raw_counts[cat] = raw_counts.get(cat, 0) + qty
            matched_any_quantified_role = True
            _mask(m.start(), m.end())

    # 2. Check for bare (unquantified) role mentions in remaining text
    bare_roles: List[str] = []
    for cat, _, bare_re in _SPECIFIC_ROLE_REGEXES:
        cur_str = "".join(chars)
        for m in bare_re.finditer(cur_str):
            # Ignore phrases like "giá vé người lớn", "vé sinh viên"
            prefix = cur_str[max(0, m.start() - 12) : m.start()]
            if re.search(r"(?:giá|vé|mức\s*thu|ưu\s*đãi|đối\s*tượng)\s*$", prefix):
                continue
            bare_roles.append(cat)
            _mask(m.start(), m.end())

    has_ambiguous_bare_role = False
    if bare_roles:
        if not matched_any_quantified_role and len(bare_roles) == 1 and explicit_party_size in (None, 1):
            raw_counts[bare_roles[0]] = 1
        else:
            has_ambiguous_bare_role = True

    tier_counts = {
        cat: raw_counts[cat]
        for cat in CANONICAL_AUDIENCE_ORDER
        if raw_counts.get(cat, 0) > 0
    }
    tier_sum = sum(tier_counts.values())

    # 3. Extract additive generic persons and declared total headcount on masked text
    additive_unaccounted = 0
    if tier_sum > 0:
        cur_str = "".join(chars)
        for m in _ADDITIVE_GENERIC_RE.finditer(cur_str):
            additive_unaccounted += _parse_qty_token(m.group("qty"))
            _mask(m.start(), m.end())

    declared_candidates: List[int] = []
    cur_str = "".join(chars)
    for m in _DECLARED_TOTAL_RE.finditer(cur_str):
        prefix = cur_str[max(0, m.start() - 10) : m.start()]
        if re.search(r"(?:đồng|vnd|vnđ|đ|k)\s*/\s*$", prefix):
            continue
        declared_candidates.append(_parse_qty_token(m.group("qty")))

    text_declared_total = declared_candidates[0] if declared_candidates else None
    effective_declared = (
        explicit_party_size
        if (isinstance(explicit_party_size, int) and explicit_party_size > 0)
        else text_declared_total
    )
    if (
        isinstance(explicit_party_size, int)
        and explicit_party_size > 0
        and text_declared_total is not None
        and explicit_party_size != text_declared_total
        and tier_sum == explicit_party_size
    ):
        effective_declared = text_declared_total

    has_any_mention = bool(
        tier_sum > 0
        or text_declared_total is not None
        or additive_unaccounted > 0
        or has_ambiguous_bare_role
        or (isinstance(explicit_party_size, int) and explicit_party_size > 0)
    )

    if not has_any_mention:
        return PartyComposition(
            total_size=1,
            tier_counts={},
            declared_total=None,
            unaccounted_count=1,
            has_mismatch=False,
            is_fully_specified=False,
            has_any_party_mention=False,
            canonical_description=None,
            insufficient_basis_reason_vi=None,
        )

    tier_desc = format_canonical_tier_breakdown(tier_counts)

    if tier_sum == 0:
        total = max(1, effective_declared or additive_unaccounted or 1)
        reason = (
            "có hạng vé chưa nêu rõ số lượng người"
            if has_ambiguous_bare_role
            else f"chỉ nêu {total} người, chưa rõ hạng vé từng người"
        )
        return PartyComposition(
            total_size=total,
            tier_counts={},
            declared_total=effective_declared,
            unaccounted_count=total,
            has_mismatch=has_ambiguous_bare_role,
            is_fully_specified=False,
            has_any_party_mention=True,
            canonical_description=f"{total} người",
            insufficient_basis_reason_vi=reason,
        )

    if has_ambiguous_bare_role:
        total = max(effective_declared or 0, tier_sum + 1)
        unacc = max(1, total - tier_sum)
        return PartyComposition(
            total_size=total,
            tier_counts=tier_counts,
            declared_total=effective_declared,
            unaccounted_count=unacc,
            has_mismatch=True,
            is_fully_specified=False,
            has_any_party_mention=True,
            canonical_description=f"{total} người ({tier_desc}, còn hạng vé chưa rõ số lượng)",
            insufficient_basis_reason_vi=f"mới rõ {tier_desc}, còn thành viên trong đoàn chưa rõ số lượng theo hạng vé",
        )

    if additive_unaccounted > 0:
        total = max(effective_declared or 0, tier_sum + additive_unaccounted)
        unacc = max(1, total - tier_sum)
        return PartyComposition(
            total_size=total,
            tier_counts=tier_counts,
            declared_total=effective_declared,
            unaccounted_count=unacc,
            has_mismatch=True,
            is_fully_specified=False,
            has_any_party_mention=True,
            canonical_description=f"{total} người ({tier_desc}, còn {unacc} người chưa rõ hạng vé)",
            insufficient_basis_reason_vi=f"tổng đoàn {total} người nhưng mới rõ {tier_desc} (còn {unacc} người chưa rõ hạng vé)",
        )

    if effective_declared is not None and effective_declared != tier_sum:
        if effective_declared > tier_sum:
            unacc = effective_declared - tier_sum
            return PartyComposition(
                total_size=effective_declared,
                tier_counts=tier_counts,
                declared_total=effective_declared,
                unaccounted_count=unacc,
                has_mismatch=True,
                is_fully_specified=False,
                has_any_party_mention=True,
                canonical_description=f"{effective_declared} người ({tier_desc}, còn {unacc} người chưa rõ hạng vé)",
                insufficient_basis_reason_vi=(
                    f"tổng đoàn {effective_declared} người nhưng mới rõ {tier_desc} "
                    f"(còn {unacc} người chưa rõ hạng vé)"
                ),
            )
        return PartyComposition(
            total_size=tier_sum,
            tier_counts=tier_counts,
            declared_total=effective_declared,
            unaccounted_count=0,
            has_mismatch=True,
            is_fully_specified=False,
            has_any_party_mention=True,
            canonical_description=f"{tier_desc} (lệch tổng đoàn {effective_declared} người)",
            insufficient_basis_reason_vi=(
                f"số lượng từng hạng ({tier_desc} = {tier_sum} người) chưa khớp tổng đoàn đã nêu ({effective_declared} người)"
            ),
        )

    return PartyComposition(
        total_size=tier_sum,
        tier_counts=tier_counts,
        declared_total=effective_declared,
        unaccounted_count=0,
        has_mismatch=False,
        is_fully_specified=True,
        has_any_party_mention=True,
        canonical_description=tier_desc,
        insufficient_basis_reason_vi=None,
    )


def parse_planner_party_composition(notes: Optional[str]) -> PartyComposition:
    """Parse structured planner notes (`Số người: ... | Yêu cầu gốc: ...`) without double-counting."""
    raw = (notes or "").strip()
    if not raw:
        return parse_party_composition_from_text("")

    segments = [seg.strip() for seg in raw.split("|") if seg.strip()]
    so_nguoi_seg: Optional[str] = None
    prompt_seg: Optional[str] = None
    for seg in segments:
        low = seg.lower()
        if low.startswith("số người:"):
            so_nguoi_seg = seg.split(":", 1)[1].strip()
        elif "yêu cầu gốc" in low and ":" in seg:
            prompt_seg = seg.split(":", 1)[1].strip()

    if so_nguoi_seg is None and prompt_seg is None:
        return parse_party_composition_from_text(raw)

    p_so = parse_party_composition_from_text(so_nguoi_seg) if so_nguoi_seg else None
    p_pr = parse_party_composition_from_text(prompt_seg) if prompt_seg else None

    if p_so and not p_pr:
        return p_so
    if p_pr and not p_so:
        return p_pr
    assert p_so is not None and p_pr is not None

    # If `Số người:` only had a generic headcount (e.g. `4 người`) while `Yêu cầu gốc:` has tiers, reconcile them!
    if not p_so.tier_counts and p_pr.tier_counts:
        return parse_party_composition_from_text(prompt_seg, explicit_party_size=p_so.total_size)
    if p_so.tier_counts and not p_pr.tier_counts:
        if p_pr.declared_total is not None:
            return parse_party_composition_from_text(so_nguoi_seg, explicit_party_size=p_pr.declared_total)
        return p_so
    if p_so.has_mismatch:
        return p_so
    if p_pr.has_mismatch:
        return p_pr
    if p_so.tier_counts != p_pr.tier_counts and p_so.tier_counts and p_pr.tier_counts:
        return PartyComposition(
            total_size=max(p_so.total_size, p_pr.total_size),
            tier_counts=p_pr.tier_counts,
            declared_total=p_so.total_size,
            unaccounted_count=abs(p_so.total_size - p_pr.total_size),
            has_mismatch=True,
            is_fully_specified=False,
            has_any_party_mention=True,
            canonical_description=p_pr.canonical_description,
            insufficient_basis_reason_vi="thông tin thành phần đoàn không thống nhất giữa các trường mô tả",
        )
    return p_pr if p_pr.tier_counts else p_so


def parse_planner_party_audience(notes: Optional[str]) -> Tuple[int, Optional[str]]:
    """Backwards-compatible helper returning `(total_party_size, single_homogeneous_audience_or_None)`."""
    comp = parse_planner_party_composition(notes)
    return comp.total_size, comp.single_homogeneous_audience


def resolve_destination_city_fold(destination: Optional[str]) -> Optional[str]:
    folded = _fold_vi(destination or "")
    if "ha long" in folded or "quang ninh" in folded:
        return "ha long"
    if "da nang" in folded:
        return "da nang"
    return None


def build_curated_destination_pricing_grounding(destination: Optional[str]) -> Optional[str]:
    """Build curated Lô 1 POI opening-hours & official ticket-price context for {destination}."""
    city_fold = resolve_destination_city_fold(destination)
    if not city_fold:
        return None

    target_city_vi = "Hạ Long" if city_fold == "ha long" else "Đà Nẵng"
    lines: List[str] = [
        f"[DANH MỤC ĐỊA ĐIỂM & BIỂU GIÁ VÉ ĐÃ XÁC MINH TẠI {target_city_vi.upper()} — BẮT BUỘC DÙNG ĐÚNG place_name VÀ CỘNG THÀNH TIỀN THEO TỪNG HẠNG VÉ CỦA ĐOÀN]:"
    ]
    for place_id, entry in CURATED_LO1_POI_PROVENANCE.items():
        if entry.get("city") != target_city_vi:
            continue
        name = entry["name"]
        hours = entry.get("opening_hours") or "Chưa có giờ mở cửa xác minh"
        price = entry.get("ticket_price")
        if price:
            price_str = (
                f"Giá vé đã xác minh: {price} "
                "(BẮT BUỘC cộng thành tiền từng hạng vé × số người tương ứng của đoàn; vé /lượt chỉ dùng chung trong cùng 1 lượt tham quan liên tiếp)"
            )
        else:
            price_str = 'Chưa có giá vé xác minh -> BẮT BUỘC đặt `"estimated_cost": null` (tuyệt đối không ghi 0)'
        lines.append(f'- place_name="{name}" (id={place_id}): Giờ mở cửa: {hours} | {price_str}')
    return "\n".join(lines) if len(lines) > 1 else None


def _dedup_rules(rules: List[PlannerTicketRule]) -> List[PlannerTicketRule]:
    seen: Set[str] = set()
    out: List[PlannerTicketRule] = []
    for r in rules:
        if r.place_id not in seen:
            seen.add(r.place_id)
            out.append(r)
    return out


def _match_lo1_rule_for_item(
    city_fold: Optional[str],
    place_name: Optional[str],
    activity: Optional[str],
    *,
    explicit_place_id: Optional[str] = None,
    context_place_id: Optional[str] = None,
    single_item_day: bool = False,
    rules_override: Optional[Sequence[PlannerTicketRule]] = None,
) -> Optional[PlannerTicketRule]:
    if not city_fold:
        return None
    rule_pool = rules_override if rules_override is not None else LO1_PLANNER_TICKET_RULES
    candidates = [r for r in rule_pool if r.city_fold == city_fold]
    if not candidates:
        return None

    pname_fold = _fold_vi(place_name or "")
    act_fold = _fold_vi(activity or "")
    pname_core = (
        pname_fold[: -len(city_fold) - 1].strip()
        if pname_fold.endswith(f" {city_fold}")
        else pname_fold
    )

    # Priority 1: Explicit verified place_id on the item within the target city
    exp_id = (explicit_place_id or "").strip()
    if exp_id:
        id_matches = [r for r in candidates if r.place_id == exp_id]
        if len(id_matches) == 1:
            return id_matches[0]

    # Priority 2: Verified place_id from conversation/trip context when item targets it
    ctx_id = (context_place_id or "").strip()
    if ctx_id:
        ctx_matches = [r for r in candidates if r.place_id == ctx_id]
        if len(ctx_matches) == 1:
            ctx_rule = ctx_matches[0]
            ctx_canon = _fold_vi(ctx_rule.canonical_name)
            other_exact = [
                r
                for r in candidates
                if r.place_id != ctx_rule.place_id
                and pname_fold
                and (pname_fold in r.aliases_fold or pname_fold == _fold_vi(r.canonical_name))
            ]
            if not other_exact:
                if (not pname_fold or pname_fold == city_fold) and single_item_day:
                    return ctx_rule
                if pname_fold and (
                    pname_fold == ctx_canon
                    or pname_fold in ctx_rule.aliases_fold
                    or (len(pname_fold) >= 4 and f" {pname_fold} " in f" {ctx_canon} ")
                    or f" {ctx_canon} " in f" {pname_fold} "
                    or any(
                        len(a) >= 6
                        and (f" {pname_fold} " in f" {a} " or f" {a} " in f" {pname_fold} ")
                        for a in ctx_rule.aliases_fold
                    )
                ):
                    return ctx_rule
                if (not pname_fold or pname_fold == city_fold) and act_fold and (
                    f" {ctx_canon} " in f" {act_fold} "
                    or any(len(a) >= 6 and f" {a} " in f" {act_fold} " for a in ctx_rule.aliases_fold)
                ):
                    return ctx_rule

    # Priority 3: City-scoped normalized name match — attach ONLY when uniquely resolved (len == 1)
    if pname_fold:
        exact_matches = _dedup_rules(
            [
                rule
                for rule in candidates
                if pname_fold in rule.aliases_fold
                or pname_fold == _fold_vi(rule.canonical_name)
                or (
                    len(pname_core.split()) >= 2
                    and (pname_core in rule.aliases_fold or pname_core == _fold_vi(rule.canonical_name))
                )
            ]
        )
        if len(exact_matches) == 1:
            return exact_matches[0]
        if len(exact_matches) >= 2:
            return None

        partial_matches = _dedup_rules(
            [
                rule
                for rule in candidates
                if any(len(alias) >= 10 and f" {alias} " in f" {pname_fold} " for alias in rule.aliases_fold)
                or (
                    len(pname_fold.split()) >= 2
                    and len(pname_fold) >= 6
                    and (
                        f" {pname_fold} " in f" {_fold_vi(rule.canonical_name)} "
                        or any(f" {pname_fold} " in f" {alias} " for alias in rule.aliases_fold)
                    )
                )
            ]
        )
        if len(partial_matches) == 1:
            return partial_matches[0]
        if len(partial_matches) >= 2:
            return None

    if act_fold and (not pname_fold or pname_fold == city_fold):
        act_matches = _dedup_rules(
            [
                rule
                for rule in candidates
                if any(len(alias) >= 10 and f" {alias} " in f" {act_fold} " for alias in rule.aliases_fold)
            ]
        )
        if len(act_matches) == 1:
            return act_matches[0]

    return None


def _parse_hhmm(val: Optional[object]) -> Optional[int]:
    if not isinstance(val, str):
        return None
    m = re.match(r"^(\d{1,2}):(\d{2})$", val.strip())
    if not m:
        return None
    hh, mm = int(m.group(1)), int(m.group(2))
    if 0 <= hh <= 23 and 0 <= mm <= 59:
        return hh * 60 + mm
    return None


def _is_same_continuous_visit(
    rule: PlannerTicketRule,
    prev_end_min: Optional[int],
    curr_start_min: Optional[int],
) -> bool:
    if prev_end_min is not None and curr_start_min is not None:
        gap = curr_start_min - prev_end_min
        if gap < 0 or gap > 90:
            return False
        if rule.midday_closure_window is not None:
            close_start, close_end = rule.midday_closure_window
            if prev_end_min <= close_start and curr_start_min >= close_end:
                return False
    return True


def _compute_single_option_tier_total(
    rule: PlannerTicketRule,
    tier_counts: Dict[str, int],
) -> Optional[int]:
    if not rule.audience_unit_prices or not tier_counts:
        return None
    total = 0
    for cat, cnt in tier_counts.items():
        if cnt <= 0:
            continue
        units = rule.audience_unit_prices.get(cat)
        if not units or len(units) != 1:
            return None
        total += units[0] * cnt
    return total


def _compute_variant_party_total(
    variant: PlannerTicketVariant,
    tier_counts: Dict[str, int],
) -> Optional[int]:
    if not tier_counts:
        return None
    total = 0
    for cat, cnt in tier_counts.items():
        if cnt <= 0:
            continue
        if cat not in variant.audience_unit_prices:
            return None
        total += variant.audience_unit_prices[cat] * cnt
    return total


def _select_ticket_variant_for_item(
    rule: PlannerTicketRule,
    party: PartyComposition,
    parsed_cost: Optional[int],
    activity_text: str,
    request_header_fold: str,
) -> Tuple[Optional[PlannerTicketVariant], Optional[int]]:
    """Resolve `(matched_variant, party_total)` using structured `activity` & request header ONLY (never AI `notes`)."""
    if not rule.ticket_variants or not party.is_fully_specified:
        return None, None

    # A 0đ value on a route/area item is ONLY a primary ticket if the party's verified total is 0đ (e.g. infant_free)
    if parsed_cost == 0:
        for v in rule.ticket_variants:
            if _compute_variant_party_total(v, party.tier_counts) == 0:
                return v, 0
        return None, None

    act_fold = _fold_vi(activity_text)
    cue_Matched_variants: List[PlannerTicketVariant] = []
    for v in rule.ticket_variants:
        if v.route_cues_fold and any(cue in act_fold for cue in v.route_cues_fold):
            cue_Matched_variants.append(v)
    if not cue_Matched_variants:
        for v in rule.ticket_variants:
            if v.route_cues_fold and any(cue in request_header_fold for cue in v.route_cues_fold):
                cue_Matched_variants.append(v)

    # 1. If explicit route cue matched (e.g. Tuyến 1 / Tuyến 2 / Tuyến 3 / Thủy Sơn / Âm Phủ), enforce it!
    if len(cue_Matched_variants) == 1:
        chosen = cue_Matched_variants[0]
        total = _compute_variant_party_total(chosen, party.tier_counts)
        if total is not None:
            return chosen, total

    # 2. Match against parsed_cost (either exact group total or 1-person unit tier for homogeneous group)
    if parsed_cost is not None:
        exact_matches: List[Tuple[PlannerTicketVariant, int]] = []
        scaled_matches: List[Tuple[PlannerTicketVariant, int]] = []
        single_aud = party.single_homogeneous_audience
        for v in rule.ticket_variants:
            v_total = _compute_variant_party_total(v, party.tier_counts)
            if v_total is None:
                continue
            if v_total == parsed_cost:
                exact_matches.append((v, v_total))
            elif single_aud and party.total_size > 1 and v.audience_unit_prices.get(single_aud) == parsed_cost:
                scaled_matches.append((v, v_total))

        candidates = exact_matches or scaled_matches
        if len(candidates) == 1:
            return candidates[0]
        if len(candidates) > 1:
            # Multiple variants share the same price (e.g., VHL1, VHL2, VHL5 all 250k/adult at Vịnh Hạ Long):
            # If all share identical covered_place_ids (e.g. VHL1 & VHL5 at Động Thiên Cung), scope is unambiguous!
            cov_sets = {frozenset(v.covered_place_ids) for v, _ in candidates}
            if len(cov_sets) == 1:
                return candidates[0]
            # Otherwise scope is ambiguous (e.g. Vịnh Hạ Long 250k without route cue -> covers Vịnh Hạ Long itself only)
            v0, tot0 = candidates[0]
            return (
                PlannerTicketVariant(
                    code=f"{v0.code}_UNSPECIFIED_SCOPE",
                    label_vi="Vé tuyến chưa nêu rõ mã tuyến",
                    audience_unit_prices=v0.audience_unit_prices,
                    covered_place_ids=(rule.place_id,),
                ),
                tot0,
            )

    # 3. Single-variant area ticket (e.g. Chùa Linh Ứng Non Nước)
    if len(rule.ticket_variants) == 1:
        v_only = rule.ticket_variants[0]
        tot_only = _compute_variant_party_total(v_only, party.tier_counts)
        if tot_only is not None:
            return v_only, tot_only

    return None, None


def _append_explanatory_note(existing: Optional[object], tag: str) -> str:
    base = str(existing).strip() if isinstance(existing, str) else ""
    if tag in base:
        return base
    return f"{base} {tag}".strip() if base else tag


def extract_time_window_from_notes(
    notes: Optional[str],
    explicit_start: Optional[str] = None,
    explicit_end: Optional[str] = None,
) -> Tuple[Optional[str], Optional[str]]:
    """Resolve `(time_window_start, time_window_end)` preferring structured fields over free-text notes."""
    s_min = _parse_hhmm(explicit_start)
    e_min = _parse_hhmm(explicit_end)
    if s_min is not None and e_min is not None:
        return f"{s_min // 60:02d}:{s_min % 60:02d}", f"{e_min // 60:02d}:{e_min % 60:02d}"

    raw = (notes or "").strip()
    if not raw:
        return None, None
    m_struct = re.search(
        r"khung\s+giờ\s+bắt\s+buộc[^:]*:\s*(\d{1,2}:\d{2})\s*-\s*(\d{1,2}:\d{2})",
        raw,
        flags=re.IGNORECASE,
    )
    if m_struct:
        sm = _parse_hhmm(m_struct.group(1))
        em = _parse_hhmm(m_struct.group(2))
        if sm is not None and em is not None:
            return f"{sm // 60:02d}:{sm % 60:02d}", f"{em // 60:02d}:{em % 60:02d}"

    m_tu = re.search(
        r"từ\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\s*(?:đến|tới|[-–—~])\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?",
        raw,
        flags=re.IGNORECASE,
    )
    if m_tu:
        sh, sm_val = int(m_tu.group(1)), int(m_tu.group(2) or 0)
        eh, em_val = int(m_tu.group(3)), int(m_tu.group(4) or 0)
        if 0 <= sh <= 23 and 0 <= sm_val <= 59 and 0 <= eh <= 23 and 0 <= em_val <= 59:
            return f"{sh:02d}:{sm_val:02d}", f"{eh:02d}:{em_val:02d}"

    m_hhmm = re.search(
        r"\b(\d{1,2})[:h](\d{2})\s*(?:đến|tới|[-–—~])\s*(\d{1,2})[:h](\d{2})\b",
        raw,
        flags=re.IGNORECASE,
    )
    if m_hhmm:
        sh, sm_val = int(m_hhmm.group(1)), int(m_hhmm.group(2))
        eh, em_val = int(m_hhmm.group(3)), int(m_hhmm.group(4))
        if 0 <= sh <= 23 and 0 <= sm_val <= 59 and 0 <= eh <= 23 and 0 <= em_val <= 59:
            return f"{sh:02d}:{sm_val:02d}", f"{eh:02d}:{em_val:02d}"
    return None, None


def filter_day_items_within_time_window(
    raw_items: List[dict],
    time_window_start: Optional[str],
    time_window_end: Optional[str],
) -> List[dict]:
    """Keep only activities whose `[start_time, end_time]` lies strictly inside `[time_window_start, time_window_end]`."""
    win_start = _parse_hhmm(time_window_start)
    win_end = _parse_hhmm(time_window_end)
    if win_start is None or win_end is None or win_start >= win_end:
        return list(raw_items)

    kept: List[dict] = []
    for raw in raw_items:
        if not isinstance(raw, dict):
            continue
        s_min = _parse_hhmm(raw.get("start_time", raw.get("time")))
        e_min = _parse_hhmm(raw.get("end_time"))
        if s_min is None or e_min is None or s_min >= e_min:
            continue
        if s_min < win_start or e_min > win_end:
            continue
        copied = dict(raw)
        copied["start_time"] = f"{s_min // 60:02d}:{s_min % 60:02d}"
        copied["end_time"] = f"{e_min // 60:02d}:{e_min % 60:02d}"
        copied["order_index"] = len(kept) + 1
        kept.append(copied)
    return kept


def normalize_day_items_for_party_pricing(
    destination: Optional[str],
    notes: Optional[str],
    raw_items: List[dict],
    *,
    context_place_id: Optional[str] = None,
    rules_override: Optional[Sequence[PlannerTicketRule]] = None,
) -> List[dict]:
    """Normalize per-day planner raw items for mixed-party pricing, per-entry visit continuity, and route coverage."""
    city_fold = resolve_destination_city_fold(destination)
    if not city_fold or not raw_items:
        return raw_items

    party = parse_planner_party_composition(notes)
    request_header_fold = _fold_vi(notes or "")
    dict_items_count = sum(1 for r in raw_items if isinstance(r, dict))

    active_single_poi_id: Optional[str] = None
    active_single_poi_end_min: Optional[int] = None
    left_single_poi_ids: Set[str] = set()
    active_route_covered_place_ids: Set[str] = set()

    normalized_items: List[dict] = []

    for raw in raw_items:
        if not isinstance(raw, dict):
            if active_single_poi_id is not None:
                left_single_poi_ids.add(active_single_poi_id)
                active_single_poi_id = None
                active_single_poi_end_min = None
            normalized_items.append(raw)
            continue

        itm = dict(raw)
        place_name = itm.get("place_name", itm.get("address"))
        raw_place_id = itm.get("place_id", itm.get("placeId"))
        activity = itm.get("activity", itm.get("name"))
        activity_str = str(activity) if activity is not None else ""
        rule = _match_lo1_rule_for_item(
            city_fold,
            str(place_name) if place_name is not None else None,
            activity_str or None,
            explicit_place_id=str(raw_place_id) if isinstance(raw_place_id, str) else None,
            context_place_id=context_place_id,
            single_item_day=(dict_items_count == 1),
            rules_override=rules_override,
        )

        # Leaving an active SINGLE_POI when moving to another POI or non-POI activity
        if active_single_poi_id is not None and (rule is None or rule.place_id != active_single_poi_id):
            left_single_poi_ids.add(active_single_poi_id)
            active_single_poi_id = None
            active_single_poi_end_min = None

        if rule is None:
            normalized_items.append(itm)
            continue

        # Canonicalize place_name (including tone/diacritic typos like "Bảo tảng Quảng Ninh") while preserving valid suffixed names like "Tháp Đồng Hồ Hạ Long"
        raw_pname_str = str(place_name).strip() if place_name is not None else ""
        if not raw_pname_str.lower().startswith(rule.canonical_name.lower()):
            itm["place_name"] = rule.canonical_name
        if not itm.get("place_id"):
            itm["place_id"] = rule.place_id

        cost_key = "estimated_cost" if "estimated_cost" in itm or "cost" not in itm else "cost"
        raw_val = itm.get(cost_key)
        parsed_cost: Optional[int] = None
        if isinstance(raw_val, (int, float)) and not isinstance(raw_val, bool):
            parsed_cost = max(0, int(raw_val))
        elif isinstance(raw_val, str) and raw_val.strip().isdigit():
            parsed_cost = max(0, int(raw_val.strip()))

        start_min = _parse_hhmm(itm.get("start_time", itm.get("startTime")))
        end_min = _parse_hhmm(itm.get("end_time", itm.get("endTime")))

        # 1. Universal verified FREE POI
        if rule.pricing_mode == "FREE" and rule.is_verified_price:
            itm[cost_key] = 0
            normalized_items.append(itm)
            continue

        # 2. Unverified POI -> never allow false 0đ
        if not rule.is_verified_price or rule.pricing_mode == "UNVERIFIED":
            if parsed_cost == 0:
                itm[cost_key] = None
            normalized_items.append(itm)
            continue

        # 3. ROUTE_TICKET / AREA_TICKET
        if rule.pricing_mode in ("ROUTE_TICKET", "AREA_TICKET"):
            if rule.place_id in active_route_covered_place_ids:
                itm[cost_key] = 0
                normalized_items.append(itm)
                continue

            if not party.is_fully_specified:
                if party.has_any_party_mention and party.insufficient_basis_reason_vi:
                    partial_known = (
                        _select_ticket_variant_for_item(
                            rule,
                            PartyComposition(
                                total_size=sum(party.tier_counts.values()),
                                tier_counts=party.tier_counts,
                                is_fully_specified=True,
                                has_any_party_mention=True,
                            ),
                            parsed_cost,
                            activity_str,
                            request_header_fold,
                        )[1]
                        if party.tier_counts
                        else None
                    )
                    detail = party.insufficient_basis_reason_vi
                    if partial_known is not None and party.tier_counts:
                        detail += f"; phần đã rõ ({format_canonical_tier_breakdown(party.tier_counts)}) tương ứng {_format_dot_vnd(partial_known)}đ"
                    itm["notes"] = _append_explanatory_note(
                        itm.get("notes"),
                        f"[Chưa đủ căn cứ xác minh giá vé: {detail}]",
                    )
                if parsed_cost == 0:
                    itm[cost_key] = None
                normalized_items.append(itm)
                continue

            variant, v_total = _select_ticket_variant_for_item(
                rule, party, parsed_cost, activity_str, request_header_fold
            )
            if variant is not None and v_total is not None:
                itm[cost_key] = v_total
                # Ensure structured route code is reflected on activity when unambiguous cue came from request header
                if (
                    variant.code in ("VHL1", "VHL5", "VHL7", "NHS_THUY_SON", "NHS_COMBO")
                    and not any(c in _fold_vi(activity_str) for c in variant.route_cues_fold)
                    and any(c in request_header_fold for c in variant.route_cues_fold)
                ):
                    itm["activity"] = f"{activity_str} ({variant.label_vi})".strip()
                active_route_covered_place_ids.update(variant.covered_place_ids)
            elif parsed_cost == 0:
                # Never infer 0đ on a paid route/area stop when no covering route ticket exists!
                itm[cost_key] = None
            normalized_items.append(itm)
            continue

        # 4. SINGLE_POI (per-entry `/lượt` rules)
        if active_single_poi_id == rule.place_id:
            if _is_same_continuous_visit(rule, active_single_poi_end_min, start_min):
                itm[cost_key] = 0
                if end_min is not None:
                    active_single_poi_end_min = end_min
                normalized_items.append(itm)
                continue
            # Midday closure or >90m gap broke continuous visit -> visitor left and returned
            left_single_poi_ids.add(rule.place_id)
            active_single_poi_id = None
            active_single_poi_end_min = None

        if rule.place_id in left_single_poi_ids:
            if rule.reentry_policy == "ALLOWED_SAME_DAY":
                itm[cost_key] = 0
                active_single_poi_id = rule.place_id
                active_single_poi_end_min = end_min
                normalized_items.append(itm)
                continue
            if rule.reentry_policy == "UNKNOWN":
                # Re-entry condition is unverified -> keep cost unverified (None), NEVER infer 0đ free!
                itm[cost_key] = None
                itm["notes"] = _append_explanatory_note(
                    itm.get("notes"),
                    "[Chưa xác minh điều kiện tái vào cửa: vé tính theo lượt, chưa có dữ liệu xác nhận miễn phí khi quay lại sau khi rời điểm]",
                )
                normalized_items.append(itm)
                continue
            # CHARGE_PER_ENTRY falls through to charge a new entry ticket below

        if not party.is_fully_specified:
            if party.has_any_party_mention and party.insufficient_basis_reason_vi:
                partial_total = _compute_single_option_tier_total(rule, party.tier_counts) if party.tier_counts else None
                detail = party.insufficient_basis_reason_vi
                if partial_total is not None and party.tier_counts:
                    detail += f"; phần đã rõ ({format_canonical_tier_breakdown(party.tier_counts)}) tương ứng {_format_dot_vnd(partial_total)}đ"
                itm["notes"] = _append_explanatory_note(
                    itm.get("notes"),
                    f"[Chưa đủ căn cứ xác minh giá vé: {detail}]",
                )
            if parsed_cost == 0:
                itm[cost_key] = None
            normalized_items.append(itm)
            continue

        exact_single_total = _compute_single_option_tier_total(rule, party.tier_counts)
        if exact_single_total is not None:
            itm[cost_key] = exact_single_total
            active_single_poi_id = rule.place_id
            active_single_poi_end_min = end_min
        elif rule.ticket_variants:
            variant, v_total = _select_ticket_variant_for_item(
                rule, party, parsed_cost, activity_str, request_header_fold
            )
            if variant is not None and v_total is not None:
                itm[cost_key] = v_total
                active_single_poi_id = rule.place_id
                active_single_poi_end_min = end_min
            elif parsed_cost == 0:
                itm[cost_key] = None
        elif parsed_cost == 0:
            itm[cost_key] = None

        normalized_items.append(itm)

    return normalized_items
