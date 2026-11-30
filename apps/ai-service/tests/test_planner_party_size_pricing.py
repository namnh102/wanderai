"""Regression tests for mixed-party ticket pricing, per-entry visit continuity, and route-ticket coverage in AI Service."""

from __future__ import annotations

import json
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient

from app.main import app
from app.routers.chat import extract_planning_request_context
from app.services.planner_party_pricing import (
    build_curated_destination_pricing_grounding,
    normalize_day_items_for_party_pricing,
    parse_party_composition_from_text,
    parse_planner_party_audience,
    parse_planner_party_composition,
)


def _mock_gemini_response(payload: dict):
    cand = SimpleNamespace(finish_reason="STOP")
    return SimpleNamespace(text=json.dumps(payload, ensure_ascii=False), candidates=[cand])


def test_reproduces_and_fixes_trip_a2113318_two_adults_museum_unit_price_bug():
    """Exact regression for trip a2113318: 2 adults at Bảo tàng Quảng Ninh must total 80.000đ, contiguous slot 2 inside same visit = 0đ."""
    buggy_llm_payload = {
        "destination": "Hạ Long",
        "total_days": 1,
        "overview": "Chuyến khám phá văn hóa và bảo tàng tại Hạ Long.",
        "best_time_to_visit": "Tháng 3 đến tháng 5",
        "general_tips": ["Chuẩn bị trang phục lịch sự."],
        "days": [
            {
                "day_number": 1,
                "title": "Khám phá Bảo tàng và Không gian Văn hóa Hạ Long",
                "items": [
                    {
                        "order_index": 1,
                        "start_time": "09:00",
                        "end_time": "10:15",
                        "activity": "Tham quan không gian trưng bày tại Bảo tàng Quảng Ninh",
                        "place_name": "Bảo tàng Quảng Ninh",
                        "notes": "Chiêm ngưỡng kiến trúc khối đen độc đáo.",
                        "estimated_cost": 40000,
                        "transport_mode": "taxi",
                    },
                    {
                        "order_index": 2,
                        "start_time": "10:30",
                        "end_time": "11:30",
                        "activity": "Khám phá chuyên đề lịch sử tại Bảo tàng Hạ Long",
                        "place_name": "Khu vực trưng bày bổ sung Bảo tàng Hạ Long",
                        "notes": "Tiếp tục tìm hiểu sâu hơn về thiên nhiên và con người Quảng Ninh.",
                        "estimated_cost": 0,
                        "transport_mode": "walking",
                    },
                ],
            }
        ],
    }

    fake_client = MagicMock()
    fake_client.models.generate_content.return_value = _mock_gemini_response(buggy_llm_payload)

    client = TestClient(app)
    with patch("app.routers.planner._client", fake_client):
        resp = client.post(
            "/planner",
            json={
                "destination": "Hạ Long",
                "days": 1,
                "budget": 500000,
                "currency": "VND",
                "interests": ["museum"],
                "notes": (
                    "Số người: 2 người lớn | Khung giờ bắt buộc trong ngày: 09:00 - 11:30 | "
                    "Tổng ngân sách mục tiêu: 500.000 VND | Yêu cầu gốc từ người dùng: "
                    "Hai người lớn đi Hạ Long từ 09:00 đến 11:30, tổng ngân sách 500.000đ, ưu tiên bảo tàng."
                ),
            },
        )

    assert resp.status_code == 200, resp.text
    body = resp.json()
    day1 = body["days"][0]
    assert day1["items"][0]["place_name"] == "Bảo tàng Quảng Ninh"
    assert day1["items"][0]["estimated_cost"] == 80000
    assert day1["items"][0]["cost_status"] == "KNOWN"

    assert day1["items"][1]["place_name"] == "Bảo tàng Quảng Ninh"
    assert day1["items"][1]["estimated_cost"] == 0
    assert day1["items"][1]["cost_status"] == "KNOWN"

    assert day1["day_cost"] == 80000
    assert body["budget_analysis"]["estimated_cost"] == 80000
    assert body["budget_analysis"]["known_cost_total"] == 80000
    assert body["budget_analysis"]["variance"] == 420000

    sent_prompt = fake_client.models.generate_content.call_args.kwargs["contents"]
    assert "Bảo tàng Quảng Ninh" in sent_prompt
    assert "40.000đ/lượt" in sent_prompt
    assert "THÀNH TIỀN CỦA CẢ ĐOÀN KHÁCH" in sent_prompt


def test_two_students_and_unverified_poi_cost_normalization():
    """2 students -> 2 * 20.000đ = 40.000đ; Tháp Đồng Hồ false 0đ -> null (UNKNOWN)."""
    llm_payload = {
        "destination": "Hạ Long",
        "total_days": 1,
        "overview": "Buổi sáng Hạ Long cho sinh viên.",
        "best_time_to_visit": "Mùa thu",
        "general_tips": ["Mang thẻ sinh viên."],
        "days": [
            {
                "day_number": 1,
                "title": "Hạ Long buổi sáng",
                "items": [
                    {
                        "order_index": 1,
                        "start_time": "08:30",
                        "end_time": "10:00",
                        "activity": "Tham quan Bảo tàng Quảng Ninh",
                        "place_name": "Bảo tàng Quảng Ninh",
                        "estimated_cost": 20000,
                    },
                    {
                        "order_index": 2,
                        "start_time": "10:15",
                        "end_time": "11:00",
                        "activity": "Check-in Tháp Đồng Hồ",
                        "place_name": "Tháp Đồng Hồ",
                        "estimated_cost": 0,
                    },
                ],
            }
        ],
    }

    fake_client = MagicMock()
    fake_client.models.generate_content.return_value = _mock_gemini_response(llm_payload)

    client = TestClient(app)
    with patch("app.routers.planner._client", fake_client):
        resp = client.post(
            "/planner",
            json={
                "destination": "Hạ Long",
                "days": 1,
                "budget": 300000,
                "notes": "Số người: 2 sinh viên | Khung giờ: 08:30 - 11:00",
            },
        )

    assert resp.status_code == 200
    body = resp.json()
    items = body["days"][0]["items"]
    assert items[0]["estimated_cost"] == 40000
    assert items[1]["estimated_cost"] is None
    assert items[1]["cost_status"] == "UNKNOWN"
    assert body["budget_analysis"]["known_cost_total"] == 40000
    assert body["budget_analysis"]["unknown_cost_item_count"] == 1
    assert body["budget_analysis"]["variance"] is None


def test_unspecified_audience_never_guesses_adult_price():
    """Generic '2 người' without explicit audience category does not overwrite estimated_cost."""
    size, aud = parse_planner_party_audience("Số người: 2 người | Đi Hạ Long sáng nay")
    assert size == 2
    assert aud is None

    grounding_dn = build_curated_destination_pricing_grounding("Đà Nẵng")
    assert grounding_dn is not None
    assert "Bảo tàng Đà Nẵng" in grounding_dn


def test_case1_mixed_group_order_independent_100k_and_mismatched_party_guard():
    """Case 1: 2 adults + 1 student == 1 student + 2 adults == 100.000đ; generic '3 người' or mismatched total keeps missing basis explicit."""
    # 1. Chat handoff extraction order-independence
    ok_a, ctx_a = extract_planning_request_context(
        "2 người lớn + 1 sinh viên đi Hạ Long từ 9h đến 12h, ngân sách 500k, lập lịch bảo tàng."
    )
    ok_b, ctx_b = extract_planning_request_context(
        "1 sinh viên + 2 người lớn đi Hạ Long từ 9h đến 12h, ngân sách 500k, lập lịch bảo tàng."
    )
    assert ok_a and ok_b
    assert ctx_a["party_size"] == 3 == ctx_b["party_size"]
    assert ctx_a["party_description"] == "2 người lớn + 1 sinh viên" == ctx_b["party_description"]

    # Word-number phrasing also matches identically
    comp_words = parse_party_composition_from_text("một sinh viên và hai người lớn")
    assert comp_words.is_fully_specified is True
    assert comp_words.total_size == 3
    assert comp_words.tier_counts == {"adult": 2, "student": 1}

    # 2. Planner endpoint computes 2 * 40.000 + 1 * 20.000 = 100.000đ regardless of order
    raw_museum_day = [
        {
            "order_index": 1,
            "start_time": "09:00",
            "end_time": "10:30",
            "activity": "Tham quan Bảo tàng Quảng Ninh",
            "place_name": "Bảo tàng Quảng Ninh",
            "estimated_cost": 40000,
        }
    ]
    norm_forward = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn + 1 sinh viên | Yêu cầu gốc: 2 người lớn + 1 sinh viên đi Hạ Long",
        raw_museum_day,
    )
    norm_reverse = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 1 sinh viên + 2 người lớn | Yêu cầu gốc: 1 sinh viên + 2 người lớn đi Hạ Long",
        raw_museum_day,
    )
    assert norm_forward[0]["estimated_cost"] == 100000
    assert norm_reverse[0]["estimated_cost"] == 100000

    # 3. Generic "3 người" -> incomplete basis, does NOT guess adult/student price, records missing basis
    comp_3_generic = parse_planner_party_composition("Số người: 3 người | Yêu cầu gốc: 3 người đi Hạ Long")
    assert comp_3_generic.is_fully_specified is False
    assert comp_3_generic.total_size == 3
    assert comp_3_generic.unaccounted_count == 3
    norm_3_generic = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 3 người | Yêu cầu gốc: 3 người đi Hạ Long",
        [{"order_index": 1, "start_time": "09:00", "end_time": "10:30", "activity": "Bảo tàng Quảng Ninh", "place_name": "Bảo tàng Quảng Ninh", "estimated_cost": 120000}],
    )
    assert norm_3_generic[0]["estimated_cost"] == 120000
    assert "[Chưa đủ căn cứ xác minh giá vé:" in norm_3_generic[0]["notes"]
    assert "3 người" in norm_3_generic[0]["notes"]

    # 4. Headcount mismatch ("Đoàn 4 người gồm 2 người lớn và 1 sinh viên") -> incomplete basis, highlights 100.000đ known part + 1 unknown person
    comp_mismatch = parse_planner_party_composition(
        "Số người: 4 người | Yêu cầu gốc: Đoàn 4 người gồm 2 người lớn và 1 sinh viên đi Hạ Long"
    )
    assert comp_mismatch.is_fully_specified is False
    assert comp_mismatch.has_mismatch is True
    assert comp_mismatch.total_size == 4
    assert comp_mismatch.unaccounted_count == 1
    norm_mismatch = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 4 người | Yêu cầu gốc: Đoàn 4 người gồm 2 người lớn và 1 sinh viên đi Hạ Long",
        [{"order_index": 1, "start_time": "09:00", "end_time": "10:30", "activity": "Bảo tàng Quảng Ninh", "place_name": "Bảo tàng Quảng Ninh", "estimated_cost": 140000}],
    )
    assert "[Chưa đủ căn cứ xác minh giá vé:" in norm_mismatch[0]["notes"]
    assert "còn 1 người chưa rõ hạng vé" in norm_mismatch[0]["notes"]
    assert "100.000đ" in norm_mismatch[0]["notes"]


def test_case2_per_entry_ticket_continuous_visit_vs_non_contiguous_reentry():
    """Case 2: Bảo tàng -> Tháp Đồng Hồ -> Bảo tàng keeps return visit unverified (None) instead of inferring 0đ free."""
    items = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:15",
                "activity": "Tham quan Bảo tàng Quảng Ninh buổi sáng",
                "place_name": "Bảo tàng Quảng Ninh",
                "estimated_cost": 40000,
            },
            {
                "order_index": 2,
                "start_time": "10:45",
                "end_time": "12:00",
                "activity": "Ra ngoài tham quan Tháp Đồng Hồ",
                "place_name": "Tháp Đồng Hồ",
                "estimated_cost": None,
            },
            {
                "order_index": 3,
                "start_time": "14:00",
                "end_time": "15:30",
                "activity": "Quay lại Bảo tàng Quảng Ninh buổi chiều",
                "place_name": "Bảo tàng Quảng Ninh",
                "estimated_cost": 0,  # Even if LLM guessed 0đ free re-entry!
            },
        ],
    )
    assert items[0]["estimated_cost"] == 80000
    assert items[1]["estimated_cost"] is None
    assert items[2]["estimated_cost"] is None
    assert "[Chưa xác minh điều kiện tái vào cửa:" in items[2]["notes"]

    # Crossing the 12:00-13:00 midday closure at Bảo tàng Quảng Ninh also breaks continuous visit
    items_midday = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "10:30",
                "end_time": "12:00",
                "activity": "Tham quan Bảo tàng ca sáng",
                "place_name": "Bảo tàng Quảng Ninh",
                "estimated_cost": 80000,
            },
            {
                "order_index": 2,
                "start_time": "13:30",
                "end_time": "15:00",
                "activity": "Quay lại Bảo tàng ca chiều",
                "place_name": "Bảo tàng Quảng Ninh",
                "estimated_cost": 0,
            },
        ],
    )
    assert items_midday[0]["estimated_cost"] == 80000
    assert items_midday[1]["estimated_cost"] is None


def test_case3_route_ticket_valid_vs_missing_vs_wrong_route_and_ignores_ai_notes():
    """Case 3: Route ticket covers stops ONLY when valid covering route is in itinerary; ignores AI notes."""
    # 3A: Valid VHL1 route covers Động Thiên Cung and Hang Đầu Gỗ
    valid_vhl1 = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn | Yêu cầu gốc: đi Tuyến 1 Vịnh Hạ Long",
        [
            {"order_index": 1, "start_time": "08:00", "end_time": "09:30", "activity": "Tham quan Vịnh Hạ Long Tuyến 1", "place_name": "Vịnh Hạ Long", "estimated_cost": 250000},
            {"order_index": 2, "start_time": "09:45", "end_time": "10:45", "activity": "Khám phá Động Thiên Cung", "place_name": "Động Thiên Cung", "estimated_cost": 250000},
            {"order_index": 3, "start_time": "11:00", "end_time": "11:50", "activity": "Tham quan Hang Đầu Gỗ", "place_name": "Hang Đầu Gỗ", "estimated_cost": 250000},
        ],
    )
    assert [x["estimated_cost"] for x in valid_vhl1] == [500000, 0, 0]

    # 3B: Missing route ticket with AI note claiming "Đã gồm trong vé tuyến VHL1" -> 0đ cleared to None
    missing_route = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:30",
                "activity": "Tham quan Động Thiên Cung",
                "place_name": "Động Thiên Cung",
                "notes": "Đã gồm trong vé tuyến VHL1",
                "estimated_cost": 0,
            }
        ],
    )
    assert missing_route[0]["estimated_cost"] is None

    # 3C: Wrong route (Tuyến 2 Sửng Sốt - Ti Tốp 250k/adult = 500k, and Tuyến 3 Cửa Vạn 200k/adult = 400k) -> does NOT cover Động Thiên Cung!
    wrong_vhl2 = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "08:00",
                "end_time": "09:30",
                "activity": "Tham quan Vịnh Hạ Long Tuyến 2 (Sửng Sốt - Ti Tốp)",
                "place_name": "Vịnh Hạ Long",
                "notes": "Đã gồm vé tuyến VHL1",  # Misleading AI note must be ignored!
                "estimated_cost": 500000,
            },
            {
                "order_index": 2,
                "start_time": "10:00",
                "end_time": "11:00",
                "activity": "Tham quan Động Thiên Cung",
                "place_name": "Động Thiên Cung",
                "notes": "Đã gồm trong vé tuyến",
                "estimated_cost": 0,
            },
        ],
    )
    assert wrong_vhl2[0]["estimated_cost"] == 500000
    assert wrong_vhl2[1]["estimated_cost"] is None


def test_luong_a_seq50_bao_tang_typo_context_place_priority_and_confusable_pois_control():
    """Luồng A (seq=50): 'Bảo tảng Quảng Ninh' typo, context place_id priority, and 2-confusable-POIs control."""
    from app.services.planner_party_pricing import LO1_PLANNER_TICKET_RULES, PlannerTicketRule
    from app.routers.chat import extract_planning_request_context

    bao_tang_id = "8f2b5a69-1293-4efe-8fc5-3a74193edd0f"

    # 1. Exact seq=50 reproduction: LLM emitted diacritic typo "Bảo tảng Quảng Ninh" without place_id
    seq50_items = normalize_day_items_for_party_pricing(
        "Hạ Long",
        "Số người: 2 người lớn + 1 sinh viên | Khung giờ bắt buộc trong ngày: 09:00 - 10:30",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:30",
                "activity": "Tham quan Bảo tàng Quảng Ninh",
                "place_name": "Bảo tảng Quảng Ninh",
                "estimated_cost": 100000,
            }
        ],
    )
    assert seq50_items[0]["place_id"] == bao_tang_id
    assert seq50_items[0]["place_name"] == "Bảo tàng Quảng Ninh"
    assert seq50_items[0]["estimated_cost"] == 100000

    # 2. Control case with TWO confusable POIs in the same city ("Chùa Linh Ứng Non Nước" vs "Chùa Linh Ứng Bãi Bụt")
    linh_ung_non_nuoc_id = "5fc0994a-e578-4a25-b375-7f079e6dc3ba"
    linh_ung_bai_but_id = "bbbbbbbb-2222-4222-8222-222222222222"
    confusable_danang_rules = [
        PlannerTicketRule(
            place_id=linh_ung_non_nuoc_id,
            canonical_name="Chùa Linh Ứng Non Nước",
            city_fold="da nang",
            pricing_mode="SINGLE_POI",
            is_verified_price=True,
            audience_unit_prices={"adult": (40000,), "student": (10000,)},
            aliases_fold=("chua linh ung non nuoc", "chua linh ung ngu hanh son"),
        ),
        PlannerTicketRule(
            place_id=linh_ung_bai_but_id,
            canonical_name="Chùa Linh Ứng Bãi Bụt",
            city_fold="da nang",
            pricing_mode="FREE",
            is_verified_price=True,
            aliases_fold=("chua linh ung bai but", "chua linh ung son tra"),
        ),
        *[r for r in LO1_PLANNER_TICKET_RULES if r.place_id != linh_ung_non_nuoc_id],
    ]

    # 2A. Ambiguous short name "Chùa Linh Ứng" WITHOUT context_place_id matches 2 candidates -> MUST NOT attach either POI!
    ambiguous_res = normalize_day_items_for_party_pricing(
        "Đà Nẵng",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:00",
                "activity": "Viếng Chùa Linh Ứng",
                "place_name": "Chùa Linh Ứng",
                "estimated_cost": 80000,
            }
        ],
        rules_override=confusable_danang_rules,
    )
    assert ambiguous_res[0].get("place_id") is None
    assert ambiguous_res[0]["place_name"] == "Chùa Linh Ứng"

    # 2B. Same ambiguous name "Chùa Linh Ứng" WITH verified context_place_id -> deterministically binds context POI!
    with_ctx_res = normalize_day_items_for_party_pricing(
        "Đà Nẵng",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:00",
                "activity": "Viếng Chùa Linh Ứng",
                "place_name": "Chùa Linh Ứng",
                "estimated_cost": 40000,
            }
        ],
        context_place_id=linh_ung_non_nuoc_id,
        rules_override=confusable_danang_rules,
    )
    assert with_ctx_res[0]["place_id"] == linh_ung_non_nuoc_id
    assert with_ctx_res[0]["place_name"] == "Chùa Linh Ứng Non Nước"
    assert with_ctx_res[0]["estimated_cost"] == 80000

    # 2C. Unique disambiguated name "Chùa Linh Ứng Bãi Bụt" WITHOUT context_place_id -> uniquely binds Bãi Bụt!
    unique_name_res = normalize_day_items_for_party_pricing(
        "Đà Nẵng",
        "Số người: 2 người lớn",
        [
            {
                "order_index": 1,
                "start_time": "09:00",
                "end_time": "10:00",
                "activity": "Viếng Chùa Linh Ứng Bãi Bụt",
                "place_name": "Chùa Linh Ứng Bãi Bụt",
                "estimated_cost": 0,
            }
        ],
        rules_override=confusable_danang_rules,
    )
    assert unique_name_res[0]["place_id"] == linh_ung_bai_but_id
    assert unique_name_res[0]["estimated_cost"] == 0

    # Verify chat planning extraction parses mixed party + 09:00-10:30 window cleanly
    can_plan, p_ctx = extract_planning_request_context(
        "Lập giúp tôi lịch 1 sinh viên + 2 người lớn đi từ 09:00 đến 10:30 ở đây"
    )
    assert can_plan is True
    assert p_ctx is not None
    assert p_ctx["party_size"] == 3
    assert p_ctx["party_description"] == "2 người lớn + 1 sinh viên"
    assert p_ctx["time_window_start"] == "09:00"
    assert p_ctx["time_window_end"] == "10:30"


def test_luong_b_seq75_planner_endpoint_filters_time_window_before_cost_and_422_when_empty(monkeypatch):
    """Luồng B (seq=75): /planner accepts structured time_window_start/end, prunes out-of-window items BEFORE summing costs, and returns 422 if empty."""
    import json
    from fastapi.testclient import TestClient
    from app.main import app
    from app.routers import planner as planner_module

    class _FakeResp:
        def __init__(self, payload: dict):
            self.text = json.dumps(payload, ensure_ascii=False)
            self.candidates = []

    seq75_raw_llm_payload = {
        "destination": "Hạ Long",
        "total_days": 1,
        "overview": "Khám phá Hạ Long.",
        "best_time_to_visit": "Quanh năm",
        "general_tips": [],
        "days": [
            {
                "day_number": 1,
                "title": "Ngày 1",
                "items": [
                    {
                        "order_index": 1,
                        "start_time": "08:30",
                        "end_time": "09:00",
                        "activity": "Check-in Tháp Đồng Hồ",
                        "place_name": "Tháp Đồng Hồ",
                        "estimated_cost": None,
                    },
                    {
                        "order_index": 2,
                        "start_time": "09:00",
                        "end_time": "10:30",
                        "activity": "Tham quan Bảo tàng Quảng Ninh",
                        "place_name": "Bảo tảng Quảng Ninh",
                        "estimated_cost": 40000,
                    },
                    {
                        "order_index": 3,
                        "start_time": "10:45",
                        "end_time": "12:00",
                        "activity": "Dạo cảng tàu quốc tế",
                        "place_name": "Ha Long International Cruise Port",
                        "estimated_cost": None,
                    },
                    {
                        "order_index": 4,
                        "start_time": "12:00",
                        "end_time": "13:30",
                        "activity": "Ăn trưa Chợ Hạ Long II",
                        "place_name": "Chợ Hạ Long II",
                        "estimated_cost": 500000,
                    },
                    {
                        "order_index": 5,
                        "start_time": "14:00",
                        "end_time": "17:00",
                        "activity": "Du thuyền Vịnh Hạ Long",
                        "place_name": "Vịnh Hạ Long",
                        "estimated_cost": 750000,
                    },
                ],
            }
        ],
    }

    captured_prompts: list[str] = []

    class _FakeModels:
        def __init__(self, payload: dict):
            self._payload = payload

        def generate_content(self, *, model, contents, config):
            captured_prompts.append(contents)
            return _FakeResp(self._payload)

    class _FakeClient:
        def __init__(self, payload: dict):
            self.models = _FakeModels(payload)

    client = TestClient(app)

    # Case B1: Exact seq=75 5-item response is pruned to ONLY 09:00-10:30 BEFORE computing totals (100.000đ, 0 unknown!)
    monkeypatch.setattr(planner_module, "_client", _FakeClient(seq75_raw_llm_payload))
    res_ok = client.post(
        "/planner",
        json={
            "destination": "Hạ Long",
            "days": 1,
            "notes": "Số người: 2 người lớn + 1 sinh viên | Khung giờ bắt buộc trong ngày: 09:00 - 10:30",
            "time_window_start": "09:00",
            "time_window_end": "10:30",
            "context_place_id": "8f2b5a69-1293-4efe-8fc5-3a74193edd0f",
            "context_place_name": "Bảo tàng Quảng Ninh",
        },
    )
    assert res_ok.status_code == 200
    body = res_ok.json()
    assert "09:00 - 10:30" in captured_prompts[0]
    assert len(body["days"]) == 1
    assert len(body["days"][0]["items"]) == 1
    only_item = body["days"][0]["items"][0]
    assert only_item["order_index"] == 1
    assert only_item["start_time"] == "09:00"
    assert only_item["end_time"] == "10:30"
    assert only_item["place_id"] == "8f2b5a69-1293-4efe-8fc5-3a74193edd0f"
    assert only_item["place_name"] == "Bảo tàng Quảng Ninh"
    assert only_item["estimated_cost"] == 100000
    assert body["days"][0]["day_cost"] == 100000
    assert body["days"][0]["unknown_cost_item_count"] == 0
    assert body["budget_analysis"]["known_cost_total"] == 100000
    assert body["budget_analysis"]["unknown_cost_item_count"] == 0
    assert body["has_schedule_violations"] is False

    # Case B2: No item lies completely inside 09:00-10:30 -> returns 422 with clear retry message
    empty_after_filter_payload = {
        "destination": "Hạ Long",
        "total_days": 1,
        "overview": "Khám phá Hạ Long.",
        "days": [
            {
                "day_number": 1,
                "title": "Ngày 1",
                "items": [
                    {
                        "order_index": 1,
                        "start_time": "08:30",
                        "end_time": "09:15",
                        "activity": "Hoạt động bắt đầu sớm trước 09:00",
                        "place_name": "Tháp Đồng Hồ",
                        "estimated_cost": None,
                    },
                    {
                        "order_index": 2,
                        "start_time": "09:30",
                        "end_time": "10:45",
                        "activity": "Hoạt động kéo dài quá 10:30",
                        "place_name": "Bảo tàng Quảng Ninh",
                        "estimated_cost": 100000,
                    },
                ],
            }
        ],
    }
    monkeypatch.setattr(planner_module, "_client", _FakeClient(empty_after_filter_payload))
    res_empty = client.post(
        "/planner",
        json={
            "destination": "Hạ Long",
            "days": 1,
            "time_window_start": "09:00",
            "time_window_end": "10:30",
        },
    )
    assert res_empty.status_code == 422
    assert "09:00 - 10:30" in res_empty.json()["detail"]
    assert "thử lại" in res_empty.json()["detail"].lower()
