"""Regression tests for 2-person (and multi-person) ticket cost multiplication in POST /planner."""

from __future__ import annotations

import json
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient

from app.main import app
from app.services.planner_party_pricing import (
    build_curated_destination_pricing_grounding,
    parse_planner_party_audience,
)


def _mock_gemini_response(payload: dict):
    cand = SimpleNamespace(finish_reason="STOP")
    return SimpleNamespace(text=json.dumps(payload, ensure_ascii=False), candidates=[cand])


def test_reproduces_and_fixes_trip_a2113318_two_adults_museum_unit_price_bug():
    """Exact regression for trip a2113318: 2 adults at Bảo tàng Quảng Ninh must total 80.000đ (not 40.000đ unit price)."""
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
                        "estimated_cost": 40000,  # Buggy 1-person unit price emitted by LLM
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

    # Second slot inside the same museum on the same day canonicalizes place_name and avoids double-charging
    assert day1["items"][1]["place_name"] == "Bảo tàng Quảng Ninh"
    assert day1["items"][1]["estimated_cost"] == 0
    assert day1["items"][1]["cost_status"] == "KNOWN"

    assert day1["day_cost"] == 80000
    assert body["budget_analysis"]["estimated_cost"] == 80000
    assert body["budget_analysis"]["known_cost_total"] == 80000
    assert body["budget_analysis"]["variance"] == 420000

    # Prompt sent to LLM must include curated Hạ Long pricing grounding & party-size instruction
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
                        "estimated_cost": 20000,  # 1-student unit price
                    },
                    {
                        "order_index": 2,
                        "start_time": "10:15",
                        "end_time": "11:00",
                        "activity": "Check-in Tháp Đồng Hồ",
                        "place_name": "Tháp Đồng Hồ",
                        "estimated_cost": 0,  # Hallucinated free on unverified POI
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
