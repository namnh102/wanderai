"""Automated regression tests for W07 Lô 16 POI grounding & session place-context retention in Wandy Chat."""

from unittest.mock import AsyncMock, patch

from fastapi import Request
from fastapi.testclient import TestClient
import pytest

from app.main import app
from app.routers import chat as chat_router
from app.security.internal_auth import InternalPrincipal, require_internal_principal

client = TestClient(app)

BTQN_PLACE_ID = "8f2b5a69-1293-4efe-8fc5-3a74193edd0f"
THAP_DONG_HO_PLACE_ID = "65562a67-84ff-44a0-990d-31917a2a9bd0"


@pytest.fixture(autouse=True)
def _override_principal_and_reset_session_places():
    chat_router._session_active_place.clear()

    async def _bound_principal(request: Request) -> InternalPrincipal:
        body = await request.json() if request.method == "POST" else {}
        return InternalPrincipal(
            user_id="w07-poi-test-user",
            bound_session_id=body.get("session_id"),
        )

    app.dependency_overrides[require_internal_principal] = _bound_principal
    try:
        yield
    finally:
        chat_router._session_active_place.clear()
        app.dependency_overrides.pop(require_internal_principal, None)


def test_case1_zero_reviews_question_with_place_id_prevents_hallucinated_reviews():
    """Case 1: Asking 'Khách từng đi đánh giá nơi này thế nào?' with Bảo tàng Quảng Ninh context
    must inject 0-review fact into prompt AND enforce clear 'chưa có đánh giá của khách trong dữ liệu' even if LLM drifts."""
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        # Simulate an LLM reply that mistakenly tries to synthesize generic praise without mentioning missing reviews
        mock_llm.return_value = {
            "response": "Du khách thường khen kiến trúc kính đen đẹp.",
            "tool_calls": [],
        }
        res = client.post(
            "/chat",
            json={
                "message": "Khách từng đi đánh giá nơi này thế nào?",
                "session_id": "sess-btqn-1",
                "place_id": BTQN_PLACE_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
        )

    assert res.status_code == 200
    body = res.json()
    sent_prompt = mock_llm.call_args.kwargs["message"]
    assert "0 đánh giá" in sent_prompt
    assert "Hiện chưa có đánh giá của khách trong dữ liệu" in sent_prompt
    assert "chưa có đánh giá của khách trong dữ liệu" in body["reply"].lower()
    assert "khen kiến trúc kính đen" not in body["reply"].lower()
    assert body["retrieval_status"] == "ok"
    assert "https://baotangthuvienquangninh.vn/vi" in body["sources"]


def test_case2_followup_price_hours_source_retains_session_place_and_marks_missing_fields():
    """Case 2: Sequential follow-up 'Giá vé và giờ mở cửa theo nguồn nào?' without re-sending place_id
    retains Bảo tàng Quảng Ninh from Turn 1, cites official source + checked date, and marks missing items."""
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        # Turn 1 establishes Bảo tàng Quảng Ninh in session
        mock_llm.return_value = {
            "response": "Hiện chưa có đánh giá của khách trong dữ liệu đối với Bảo tàng Quảng Ninh.",
            "tool_calls": [],
        }
        r1 = client.post(
            "/chat",
            json={
                "message": "Khách từng đi đánh giá nơi này thế nào?",
                "session_id": "sess-btqn-seq",
                "place_id": BTQN_PLACE_ID,
            },
        )
        assert r1.status_code == 200

        # Turn 2 omits place_id & place_name (pure follow-up pronoun / implicit question)
        mock_llm.return_value = {
            "response": (
                "Theo nguồn chính thức Cổng thông tin Bảo tàng – Thư viện Quảng Ninh, "
                "vé người lớn là 40.000đ/lượt, sinh viên 20.000đ/lượt, học sinh 10.000đ/lượt, trẻ dưới 1,2m miễn phí; "
                "giờ mở cửa ban ngày 08:00–12:00 và 13:00–17:00 hàng ngày."
            ),
            "tool_calls": [],
        }
        r2 = client.post(
            "/chat",
            json={
                "message": "Giá vé và giờ mở cửa theo nguồn nào?",
                "session_id": "sess-btqn-seq",
            },
        )

    assert r2.status_code == 200
    b2 = r2.json()
    # RAG query was automatically prefixed with the active session POI name
    assert "Bảo tàng Quảng Ninh" in mock_rg.call_args_list[-1].args[0]
    sent_turn2 = mock_llm.call_args_list[-1].kwargs["message"]
    assert "https://baotangthuvienquangninh.vn/vi" in sent_turn2
    assert "27/11/2026" in sent_turn2
    assert "Bảo tàng đêm" in sent_turn2
    # Guardrail ensures checked date, official URL, and missing/unverified fields are present in reply
    assert "27/11/2026" in b2["reply"]
    assert "https://baotangthuvienquangninh.vn/vi" in b2["reply"]
    assert ("chưa xác minh" in b2["reply"].lower()) or ("còn thiếu" in b2["reply"].lower())
    assert "https://baotangthuvienquangninh.vn/vi" in b2["sources"]


def test_unverified_lo1_poi_thap_dong_ho_keeps_price_and_hours_unverified():
    """Unverified Lô 16 POI (Tháp Đồng Hồ) never fabricates 0đ or 24/7."""
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        mock_llm.return_value = {
            "response": "Hiện chưa có thông tin giá vé và giờ mở cửa đã xác minh cho Tháp Đồng Hồ.",
            "tool_calls": [],
        }
        res = client.post(
            "/chat",
            json={
                "message": "Giá vé và giờ mở cửa theo nguồn nào?",
                "session_id": "sess-tdh",
                "place_id": THAP_DONG_HO_PLACE_ID,
            },
        )
    assert res.status_code == 200
    sent = mock_llm.call_args.kwargs["message"]
    assert "không tự gán 0đ" in sent
    assert "Chưa có thông tin giờ mở cửa đã xác minh" in sent


def test_place_switch_from_bao_tang_quang_ninh_to_thap_dong_ho_wipes_museum_context():
    """Switching from Bảo tàng Quảng Ninh -> Tháp Đồng Hồ on the same session_id and asking
    'nơi này có giá vé bao nhiêu?' must clear museum LLM history, return only Tháp Đồng Hồ sources,
    and state clearly that Tháp Đồng Hồ has no verified price (even if LLM attempts to leak 40.000đ)."""
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.clear_session"
    ) as mock_clear, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        # Turn 1: Bảo tàng Quảng Ninh
        mock_llm.return_value = {
            "response": "Bảo tàng Quảng Ninh có giá vé người lớn 40.000đ/lượt.",
            "tool_calls": [],
        }
        r1 = client.post(
            "/chat",
            json={
                "message": "Giá vé nơi này thế nào?",
                "session_id": "sess-switch-lo1",
                "place_id": BTQN_PLACE_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
        )
        assert r1.status_code == 200
        assert mock_clear.call_count == 0

        # Turn 2: Switch to Tháp Đồng Hồ (unverified price) and ask "nơi này có giá vé bao nhiêu?"
        # Simulate an LLM reply that mistakenly leaks Bảo tàng Quảng Ninh 40.000đ
        mock_llm.return_value = {
            "response": "Vé người lớn của Bảo tàng Quảng Ninh là 40.000đ/lượt.",
            "tool_calls": [],
        }
        r2 = client.post(
            "/chat",
            json={
                "message": "nơi này có giá vé bao nhiêu?",
                "session_id": "sess-switch-lo1",
                "place_id": THAP_DONG_HO_PLACE_ID,
                "place_name": "Tháp Đồng Hồ",
            },
        )

    assert r2.status_code == 200
    b2 = r2.json()
    assert mock_clear.call_count == 1
    assert "Tháp Đồng Hồ" in mock_rg.call_args_list[-1].args[0]
    assert "Bảo tàng Quảng Ninh" not in mock_rg.call_args_list[-1].args[0]
    assert b2["sources"] == [
        "https://quangninh.gov.vn",
        "https://www.openstreetmap.org/way/674228542",
    ]
    assert "baotangthuvienquangninh.vn" not in " ".join(b2["sources"])
    assert "Tháp Đồng Hồ" in b2["reply"]
    assert "chưa có thông tin giá vé đã xác minh" in b2["reply"].lower()
    assert "40.000" not in b2["reply"]
    assert "bảo tàng quảng ninh" not in b2["reply"].lower()


def test_place_switch_from_bao_tang_quang_ninh_to_non_lo1_poi_never_falls_back_to_museum():
    """Switching from Bảo tàng Quảng Ninh -> a non-Lô-16 POI (e.g. Chùa Long Tiên) must override
    session place context instead of falling back to Bảo tàng Quảng Ninh."""
    non_lo1_id = "11111111-2222-4333-8444-555555555555"
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.services.lo1_poi_provenance.fetch_generic_place_record",
        new=AsyncMock(
            return_value={
                "id": non_lo1_id,
                "name": "Chùa Long Tiên",
                "destination_name": "Hạ Long",
                "opening_hours": None,
                "osm_source_id": "way/9876543",
            }
        ),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        mock_llm.return_value = {
            "response": "Bảo tàng Quảng Ninh có vé 40.000đ.",
            "tool_calls": [],
        }
        client.post(
            "/chat",
            json={
                "message": "Giá vé?",
                "session_id": "sess-switch-generic",
                "place_id": BTQN_PLACE_ID,
            },
        )

        mock_llm.return_value = {
            "response": "Đối với Chùa Long Tiên, hiện chưa có thông tin giá vé đã xác minh trong dữ liệu hiện có.",
            "tool_calls": [],
        }
        r2 = client.post(
            "/chat",
            json={
                "message": "nơi này có giá vé bao nhiêu?",
                "session_id": "sess-switch-generic",
                "place_id": non_lo1_id,
                "place_name": "Chùa Long Tiên",
            },
        )

    assert r2.status_code == 200
    b2 = r2.json()
    assert "Chùa Long Tiên" in mock_rg.call_args_list[-1].args[0]
    assert mock_rg.call_args_list[-1].kwargs.get("place_id") == non_lo1_id
    assert b2["sources"] == ["https://www.openstreetmap.org/way/9876543"]
    assert "baotangthuvienquangninh.vn" not in " ".join(b2["sources"])
    assert "Chùa Long Tiên" in b2["reply"]
    assert "chưa có thông tin giá vé đã xác minh" in b2["reply"].lower()
    assert "bảo tàng quảng ninh" not in b2["reply"].lower()


def test_banh_xeo_ba_duong_2115_surfaces_both_2100_and_2130_sources_reason_and_checked_date():
    """Asking '21:15 còn ăn được không?' bound to Bánh Xèo Bà Dưỡng must:
    - scope RAG retrieval strictly to place_id=62a874a9-13e2-44d2-95b5-30e980b98965,
    - expose both 21:00 (Visit Da Nang) and 21:30 (OpenStreetMap) with URLs and checked date 30/11/2026,
    - explain why 21:15 cannot be affirmed with certainty (even if LLM attempts an unqualified 'vẫn có thể ăn được')."""
    ba_duong_id = "62a874a9-13e2-44d2-95b5-30e980b98965"
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(
            return_value=(
                "Bánh Xèo Bà Dưỡng thuộc nhóm nhà hàng tại Đà Nẵng. Giờ mở cửa: Mo-Su 09:30-21:30.",
                ["https://www.openstreetmap.org/node/4541527689"],
            )
        ),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        mock_llm.return_value = {
            "response": "Có, bạn vẫn có thể ăn được vì quán mở đến 21:30.",
            "tool_calls": [],
        }
        res = client.post(
            "/chat",
            json={
                "message": "21:15 còn ăn được không?",
                "session_id": "sess-ba-duong-2115",
                "place_id": ba_duong_id,
                "place_name": "Bánh Xèo Bà Dưỡng",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert mock_rg.call_args.kwargs.get("place_id") == ba_duong_id
    sent_prompt = mock_llm.call_args.kwargs["message"]
    assert "09:30 - 21:00" in sent_prompt
    assert "Mo-Su 09:30-21:30" in sent_prompt
    assert "https://visitdanang.travel/vi/banh-xeo-ba-duong" in sent_prompt
    assert "https://www.openstreetmap.org/node/4541527689" in sent_prompt
    assert "30/11/2026" in sent_prompt
    reply = body["reply"]
    assert "21:00" in reply and "21:30" in reply
    assert "chưa thể khẳng định" in reply.lower()
    assert "https://visitdanang.travel/vi/banh-xeo-ba-duong" in reply
    assert "https://www.openstreetmap.org/node/4541527689" in reply
    assert "30/11/2026" in reply
    assert body["sources"] == [
        "https://visitdanang.travel/vi/banh-xeo-ba-duong",
        "https://www.openstreetmap.org/node/4541527689",
    ]


def test_place_id_expands_retrieval_and_tools_only_when_user_asks_for_alternatives():
    """When bound to a POI, RAG stays scoped to place_id by default and expands only on explicit alternative requests."""
    ba_duong_id = "62a874a9-13e2-44d2-95b5-30e980b98965"
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        mock_llm.return_value = {
            "response": (
                "Hiện chưa thể khẳng định chắc chắn vì Visit Da Nang (https://visitdanang.travel/vi/banh-xeo-ba-duong) "
                "ghi đóng cửa 21:00 còn OpenStreetMap (https://www.openstreetmap.org/node/4541527689) ghi 21:30 "
                "(kiểm tra ngày 30/11/2026)."
            ),
            "tool_calls": [],
        }
        client.post(
            "/chat",
            json={
                "message": "21:15 còn ăn được không?",
                "session_id": "sess-alt-check",
                "place_id": ba_duong_id,
            },
        )
        assert mock_rg.call_args_list[-1].kwargs.get("place_id") == ba_duong_id
        tools_turn1 = [t.name for t in mock_llm.call_args_list[-1].kwargs["tools"]]
        assert "search_places" not in tools_turn1

        mock_llm.return_value = {
            "response": "Bạn có thể tham khảo một số quán khác gần đó mở muộn hơn.",
            "tool_calls": [],
        }
        client.post(
            "/chat",
            json={
                "message": "Nếu đóng cửa rồi thì gợi ý quán khác thay thế gần đó?",
                "session_id": "sess-alt-check",
            },
        )
        assert "place_id" not in mock_rg.call_args_list[-1].kwargs
        tools_turn2 = [t.name for t in mock_llm.call_args_list[-1].kwargs["tools"]]
        assert "search_places" in tools_turn2


def test_transition_from_single_poi_photo_video_to_multi_poi_trip_planning(monkeypatch):
    """Reconciliation regression test (#118 + #119 + #120 + #121):
    1) Single-POI factual turn scopes RAG by place_id and locks search_places.
    2) Follow-up combined media turn returns both verified photos and experience videos for that POI.
    3) Subsequent trip-planning turn on the same session un-scopes place_id, re-enables search_places,
       drops single-POI focus lock, and exposes can_plan_trip + planning_context."""
    monkeypatch.setenv("YOUTUBE_API_KEY", "")
    btqn_db_row = {
        "id": BTQN_PLACE_ID,
        "name": "Bảo tàng Quảng Ninh",
        "cover_image": (
            "https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f1/"
            "Quang_Ninh_Museum_facade_1.jpg/960px-Quang_Ninh_Museum_facade_1.jpg"
        ),
        "images": [
            "https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f1/"
            "Quang_Ninh_Museum_facade_1.jpg/960px-Quang_Ninh_Museum_facade_1.jpg"
        ],
        "destination_name": "Hạ Long",
        "source_name": "osm",
        "source_id": "node/5395107122",
        "raw_data": {},
    }
    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_photos._fetch_db_place_photo_row",
        new=AsyncMock(return_value=btqn_db_row),
    ), patch(
        "app.tools.search_poi_videos._fetch_db_youtube_poi_videos",
        new=AsyncMock(return_value=[]),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(
            return_value=(
                "Bảo tàng Quảng Ninh và Vịnh Hạ Long là các điểm tham quan tại Hạ Long.",
                ["https://www.openstreetmap.org/node/5395107122"],
            )
        ),
    ) as mock_rg, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new_callable=AsyncMock,
    ) as mock_llm:
        # Turn 1: Factual single-POI query -> place_id scoped
        mock_llm.return_value = {
            "response": "Vé người lớn Bảo tàng Quảng Ninh là 40.000đ/lượt.",
            "tool_calls": [],
        }
        r1 = client.post(
            "/chat",
            json={
                "message": "Giá vé ở đây thế nào?",
                "session_id": "sess-rc3-reconcile",
                "place_id": BTQN_PLACE_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
        )
        assert r1.status_code == 200
        assert mock_rg.call_args_list[-1].kwargs.get("place_id") == BTQN_PLACE_ID
        assert "search_places" not in [
            t.name for t in mock_llm.call_args_list[-1].kwargs["tools"]
        ]

        # Turn 2: Combined photo + video follow-up on same session -> both cards returned
        mock_llm.return_value = {"response": "OK", "tool_calls": []}
        r2 = client.post(
            "/chat",
            json={
                "message": "Cho tôi xem ảnh và video ở đây",
                "session_id": "sess-rc3-reconcile",
            },
        )
        assert r2.status_code == 200
        b2 = r2.json()
        assert b2["photo_status"] == "ok"
        assert len(b2["photos"]) == 1
        assert b2["photos"][0]["place_id"] == BTQN_PLACE_ID
        assert 1 <= len(b2["videos"]) <= 3

        # Turn 3: Switch to multi-POI itinerary planning on same session -> un-scoped RAG + search_places enabled
        mock_llm.return_value = {
            "response": (
                "Gợi ý lịch trình Hạ Long 2 ngày cho 2 người trong ngân sách 500.000đ gồm "
                "Bảo tàng Quảng Ninh, Núi Bài Thơ và Chợ Hạ Long I."
            ),
            "tool_calls": [],
        }
        r3 = client.post(
            "/chat",
            json={
                "message": "Lập lịch trình Hạ Long 2 ngày cho 2 người, ngân sách 500.000đ",
                "session_id": "sess-rc3-reconcile",
            },
        )
        assert r3.status_code == 200
        b3 = r3.json()
        assert "place_id" not in mock_rg.call_args_list[-1].kwargs
        tools_turn3 = [t.name for t in mock_llm.call_args_list[-1].kwargs["tools"]]
        assert "search_places" in tools_turn3
        sent_turn3 = mock_llm.call_args_list[-1].kwargs["message"]
        assert "KHÔNG tự ý gợi ý hay chèn tên quán ăn/địa điểm khác" not in sent_turn3
        assert b3["can_plan_trip"] is True
        assert b3["planning_context"] is not None
        assert b3["planning_context"]["total_budget"] == 500000



