"""Deterministic Lô 1 audience-aware party-size ticket pricing & grounding for AI Trip Planner.

Fixes the party-size multiplication gap where smaller LLMs emit a 1-person unit ticket price
(e.g., 40.000đ for 1 adult at Bảo tàng Quảng Ninh) instead of the group line-total
(2 adults × 40.000đ = 80.000đ), and prevents double-charging when two activities in the same day
visit the same ticketed POI or shared route/area ticket.
"""

from __future__ import annotations

from dataclasses import dataclass
import re
import unicodedata
from typing import Dict, List, Optional, Tuple

from app.services.lo1_poi_provenance import CURATED_LO1_POI_PROVENANCE


def _fold_vi(text: str) -> str:
    norm = unicodedata.normalize("NFD", text or "")
    stripped = "".join(ch for ch in norm if unicodedata.category(ch) != "Mn")
    stripped = stripped.replace("đ", "d").replace("Đ", "d").lower()
    return re.sub(r"\s+", " ", stripped).strip()


@dataclass(frozen=True)
class PlannerTicketRule:
    place_id: str
    canonical_name: str
    city_fold: str
    pricing_mode: str  # SINGLE_POI | FREE | ROUTE_TICKET | AREA_TICKET | UNVERIFIED
    is_verified_price: bool
    audience_unit_prices: Optional[Dict[str, Tuple[int, ...]]] = None
    ticket_group_id: Optional[str] = None
    aliases_fold: Tuple[str, ...] = ()


LO1_PLANNER_TICKET_RULES: Tuple[PlannerTicketRule, ...] = (
    PlannerTicketRule(
        place_id="8f2b5a69-1293-4efe-8fc5-3a74193edd0f",
        canonical_name="Bảo tàng Quảng Ninh",
        city_fold="ha long",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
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
        place_id="ade2140c-7945-4044-b99a-b1a028edce9e",
        canonical_name="Vịnh Hạ Long",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_group_id="HALONG_BAY_DAY_ROUTE",
        audience_unit_prices={
            "adult": (250000, 300000, 200000, 70000, 600000, 500000, 550000, 750000),
            "senior": (125000, 150000, 100000, 35000, 300000),
            "infant_free": (0,),
        },
        aliases_fold=("vinh ha long",),
    ),
    PlannerTicketRule(
        place_id="9a979427-a0bb-421d-b75f-2a6ee79b120b",
        canonical_name="Động Thiên Cung",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_group_id="HALONG_BAY_DAY_ROUTE",
        audience_unit_prices={
            "adult": (250000, 600000),
            "senior": (125000, 300000),
            "infant_free": (0,),
        },
        aliases_fold=("dong thien cung",),
    ),
    PlannerTicketRule(
        place_id="9fbcb0b4-27bc-4482-a8e3-8be6e3c72677",
        canonical_name="Hang Đầu Gỗ",
        city_fold="ha long",
        pricing_mode="ROUTE_TICKET",
        is_verified_price=True,
        ticket_group_id="HALONG_BAY_DAY_ROUTE",
        audience_unit_prices={
            "adult": (250000, 600000),
            "senior": (125000, 300000),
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
        audience_unit_prices={
            "adult": (380000, 369000),
            "child": (280000, 272000),
            "infant_free": (0,),
        },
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
        place_id="6f758ad7-5685-57b5-9913-d28e15bdb7c5",
        canonical_name="Ngũ Hành Sơn",
        city_fold="da nang",
        pricing_mode="SINGLE_POI",
        is_verified_price=True,
        ticket_group_id="DANANG_NGU_HANH_SON_THUY_SON",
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
        place_id="5fc0994a-e578-4a25-b375-7f079e6dc3ba",
        canonical_name="Chùa Linh Ứng",
        city_fold="da nang",
        pricing_mode="AREA_TICKET",
        is_verified_price=True,
        ticket_group_id="DANANG_NGU_HANH_SON_THUY_SON",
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
    "một": 1,
    "mot": 1,
    "hai": 2,
    "ba": 3,
    "bốn": 4,
    "bon": 4,
    "tư": 4,
    "năm": 5,
    "nam": 5,
    "sáu": 6,
    "sau": 6,
    "bảy": 7,
    "tám": 8,
    "chín": 9,
    "mười": 10,
}

_AUDIENCE_PATTERNS: Tuple[Tuple[str, re.Pattern[str], str], ...] = (
    (
        "resident_danang",
        re.compile(r"\b(\d{1,2})?\s*(?:người\s+|khách\s+)?thường\s*trú\s*(?:đà\s*nẵng|quảng\s*nam)\b", re.I),
        r"(?:người\s+|khách\s+)?thường\s*trú\s*(?:đà\s*nẵng|quảng\s*nam)",
    ),
    (
        "student",
        re.compile(r"\b(\d{1,2})?\s*(?:bạn\s+)?(?:sinh\s*viên|học\s*viên)\b", re.I),
        r"(?:bạn\s+)?(?:sinh\s*viên|học\s*viên)",
    ),
    (
        "infant_free",
        re.compile(r"\b(\d{1,2})?\s*trẻ\s*(?:em\s*)?(?:dưới\s*1[.,]2\s*m|<\s*1[.,]2\s*m|dưới\s*6\s*tuổi|<\s*6\s*tuổi)\b", re.I),
        r"trẻ\s*(?:em\s*)?(?:dưới\s*1[.,]2\s*m|<\s*1[.,]2\s*m|dưới\s*6\s*tuổi|<\s*6\s*tuổi)",
    ),
    (
        "child",
        re.compile(r"\b(\d{1,2})?\s*(?:học\s*sinh|trẻ\s*em)\b", re.I),
        r"(?:học\s*sinh|trẻ\s*em)",
    ),
    (
        "senior",
        re.compile(r"\b(\d{1,2})?\s*(?:người\s*cao\s*tuổi|cụ\s*già)\b", re.I),
        r"(?:người\s*cao\s*tuổi|cụ\s*già)",
    ),
    (
        "adult",
        re.compile(r"\b(\d{1,2})?\s*người\s*lớn\b", re.I),
        r"người\s*lớn",
    ),
)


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
        f"[DANH MỤC ĐỊA ĐIỂM & BIỂU GIÁ VÉ ĐÃ XÁC MINH TẠI {target_city_vi.upper()} — BẮT BUỘC DÙNG ĐÚNG place_name VÀ NHÂN ĐƠN GIÁ VÉ × SỐ NGƯỜI]:"
    ]
    for place_id, entry in CURATED_LO1_POI_PROVENANCE.items():
        if entry.get("city") != target_city_vi:
            continue
        name = entry["name"]
        hours = entry.get("opening_hours") or "Chưa có giờ mở cửa xác minh"
        price = entry.get("ticket_price")
        if price:
            price_str = f"Giá vé đã xác minh: {price} (BẮT BUỘC nhân đơn giá đối tượng × số người để ra estimated_cost của cả đoàn)"
        else:
            price_str = 'Chưa có giá vé xác minh -> BẮT BUỘC đặt `"estimated_cost": null` (tuyệt đối không ghi 0)'
        lines.append(f"- place_name=\"{name}\" (id={place_id}): Giờ mở cửa: {hours} | {price_str}")
    return "\n".join(lines) if len(lines) > 1 else None


def parse_planner_party_audience(notes: Optional[str]) -> Tuple[int, Optional[str]]:
    """Extract (party_size, explicit_audience_category) from planner notes without guessing 'adult'."""
    text = (notes or "").strip()
    if not text:
        return 1, None

    detected_size: Optional[int] = None
    explicit_num = re.search(r"số\s*người\s*:\s*(\d{1,2})\b", text, re.I)
    if explicit_num:
        val = int(explicit_num.group(1))
        if val > 0:
            detected_size = val

    lowered = text.lower()
    audience: Optional[str] = None
    for cat, pattern, word_rhs in _AUDIENCE_PATTERNS:
        matched_word_size: Optional[int] = None
        for word, num in _VIET_NUMBER_WORDS.items():
            if re.search(rf"\b{re.escape(word)}\s+{word_rhs}\b", lowered, re.I):
                matched_word_size = num
                break
        m = pattern.search(lowered)
        if matched_word_size is not None or m is not None:
            audience = cat
            if detected_size is None:
                if m and m.group(1):
                    detected_size = int(m.group(1))
                elif matched_word_size is not None:
                    detected_size = matched_word_size
                else:
                    detected_size = 1
            break

    if detected_size is None:
        generic_num = re.search(r"\b(\d{1,2})\s*(?:người|khách|bạn)\b", lowered, re.I)
        if generic_num:
            detected_size = max(1, int(generic_num.group(1)))
        else:
            for word, num in _VIET_NUMBER_WORDS.items():
                if re.search(rf"\b{re.escape(word)}\s+(?:người|khách)\b", lowered, re.I):
                    detected_size = num
                    break

    return max(1, detected_size or 1), audience


def _match_lo1_rule_for_item(
    city_fold: Optional[str],
    place_name: Optional[str],
    activity: Optional[str],
) -> Optional[PlannerTicketRule]:
    if not city_fold:
        return None
    candidates = [r for r in LO1_PLANNER_TICKET_RULES if r.city_fold == city_fold]
    if not candidates:
        return None

    pname_fold = _fold_vi(place_name or "")
    act_fold = _fold_vi(activity or "")

    # 1. Exact alias match on place_name
    if pname_fold:
        for rule in candidates:
            if pname_fold in rule.aliases_fold or pname_fold == _fold_vi(rule.canonical_name):
                return rule
        # 2. Substring alias match on place_name (e.g. "Khu vực trưng bày bổ sung Bảo tàng Hạ Long")
        for rule in candidates:
            for alias in rule.aliases_fold:
                if len(alias) >= 10 and alias in pname_fold:
                    return rule

    # 3. Fallback unambiguous match on activity when place_name is empty/generic
    if act_fold and (not pname_fold or pname_fold == city_fold):
        for rule in candidates:
            for alias in rule.aliases_fold:
                if len(alias) >= 10 and alias in act_fold:
                    return rule

    return None


def normalize_day_items_for_party_pricing(
    destination: Optional[str],
    notes: Optional[str],
    raw_items: List[dict],
) -> List[dict]:
    """Normalize per-day planner raw item dicts for party-size multiplication & same-day ticket deduplication."""
    city_fold = resolve_destination_city_fold(destination)
    if not city_fold or not raw_items:
        return raw_items

    party_size, audience = parse_planner_party_audience(notes)
    charged_groups_in_day: set[str] = set()
    normalized_items: List[dict] = []

    for raw in raw_items:
        if not isinstance(raw, dict):
            normalized_items.append(raw)
            continue

        itm = dict(raw)
        place_name = itm.get("place_name", itm.get("address"))
        activity = itm.get("activity", itm.get("name"))
        rule = _match_lo1_rule_for_item(
            city_fold,
            str(place_name) if place_name is not None else None,
            str(activity) if activity is not None else None,
        )
        if rule is None:
            normalized_items.append(itm)
            continue

        # Canonicalize place_name when LLM emitted an alias/sub-zone (preserving valid suffixed names like "Tháp Đồng Hồ Hạ Long")
        pname_fold_now = _fold_vi(str(place_name) if place_name is not None else "")
        canon_fold = _fold_vi(rule.canonical_name)
        if not pname_fold_now.startswith(canon_fold):
            itm["place_name"] = rule.canonical_name
        cost_key = "estimated_cost" if "estimated_cost" in itm or "cost" not in itm else "cost"
        raw_val = itm.get(cost_key)
        parsed_cost: Optional[int] = None
        if isinstance(raw_val, (int, float)) and not isinstance(raw_val, bool):
            parsed_cost = max(0, int(raw_val))
        elif isinstance(raw_val, str) and raw_val.strip().isdigit():
            parsed_cost = max(0, int(raw_val.strip()))

        if rule.pricing_mode == "FREE" and rule.is_verified_price:
            itm[cost_key] = 0
            normalized_items.append(itm)
            continue

        if not rule.is_verified_price or rule.pricing_mode == "UNVERIFIED":
            # Prevent false "0đ" on POIs whose ticket/service fee is explicitly unverified
            if parsed_cost == 0:
                itm[cost_key] = None
            normalized_items.append(itm)
            continue

        group_key = rule.ticket_group_id or f"POI:{rule.place_id}"
        if group_key in charged_groups_in_day:
            # Second visit to the same ticketed POI / route / area on the same day is covered (0đ)
            itm[cost_key] = 0
            normalized_items.append(itm)
            continue

        if audience and rule.audience_unit_prices and audience in rule.audience_unit_prices:
            allowed_units = rule.audience_unit_prices[audience]
            if len(allowed_units) == 1:
                # Single official verified unit price for this explicit audience -> exact unit * party_size
                exact_total = allowed_units[0] * party_size
                itm[cost_key] = exact_total
                if exact_total > 0:
                    charged_groups_in_day.add(group_key)
            elif parsed_cost is not None:
                if any(u * party_size == parsed_cost for u in allowed_units):
                    if parsed_cost > 0:
                        charged_groups_in_day.add(group_key)
                elif party_size > 1 and parsed_cost in allowed_units:
                    # LLM emitted 1-person unit tier -> multiply by party_size
                    scaled = parsed_cost * party_size
                    itm[cost_key] = scaled
                    if scaled > 0:
                        charged_groups_in_day.add(group_key)

        normalized_items.append(itm)

    return normalized_items
