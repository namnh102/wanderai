"""Tests for Wandy verified POI photos:
1. Optional backward-compatible fields on ChatResponse
2. Up to 3 verified photos from source data ('Cho tôi xem ảnh ở đây', 'Quán này trông thế nào?', 'Có ảnh bảo tàng không?')
3. Empty verified photos state ('GoMate chưa có ảnh đã xác minh cho địa điểm này')
4. Unidentified place -> prompt user to pick a place first ('needs_place_selection' + candidates)
5. Combined query 'Cho tôi xem ảnh và video ở đây' returning both photos and videos."""

from unittest.mock import AsyncMock, patch

from fastapi import Request
from fastapi.testclient import TestClient
import pytest

from app.main import app
from app.routers import chat as chat_router
from app.security.internal_auth import InternalPrincipal, require_internal_principal

client = TestClient(app)

ETHNOLOGY_MUSEUM_ID = "f0d424bd-f722-540f-8964-5e6fd8875b56"  # 4 images in pilot manifest -> capped at 3
DA_NANG_MUSEUM_ID = "cb6cce60-8270-5f43-b9f7-42de2d7d7da3"  # 2 images in pilot manifest
BXBD_PLACE_ID = "62a874a9-13e2-44d2-95b5-30e980b98965"  # 0 images -> empty state


@pytest.fixture(autouse=True)
def _override_principal_and_reset_state():
    chat_router._session_active_place.clear()

    async def _bound_principal(request: Request) -> InternalPrincipal:
        body = await request.json() if request.method == "POST" else {}
        return InternalPrincipal(
            user_id="photo-test-user",
            bound_session_id=body.get("session_id"),
        )

    app.dependency_overrides[require_internal_principal] = _bound_principal
    try:
        yield
    finally:
        chat_router._session_active_place.clear()
        app.dependency_overrides.pop(require_internal_principal, None)


@pytest.mark.parametrize(
    "prompt",
    [
        "Cho tôi xem ảnh ở đây",
        "Quán này trông thế nào?",
        "Có ảnh bảo tàng không?",
    ],
)
def test_open_poi_returns_at_most_3_verified_photos_with_source_urls(prompt: str):
    sample_db_row = {
        "id": ETHNOLOGY_MUSEUM_ID,
        "name": "Bảo tàng Dân tộc học Việt Nam",
        "cover_image": "https://upload.wikimedia.org/wikipedia/commons/sample1.jpg",
        "images": [
            "https://upload.wikimedia.org/wikipedia/commons/sample1.jpg",
            "https://upload.wikimedia.org/wikipedia/commons/sample2.jpg",
            "https://upload.wikimedia.org/wikipedia/commons/sample3.jpg",
            "https://upload.wikimedia.org/wikipedia/commons/sample4.jpg",
        ],
        "destination_name": "Hà Nội",
        "source_name": "osm",
        "source_id": "way/123456",
        "raw_data": {},
    }

    with patch(
        "app.services.lo1_poi_provenance.fetch_generic_place_record",
        new=AsyncMock(
            return_value={
                "id": ETHNOLOGY_MUSEUM_ID,
                "name": "Bảo tàng Dân tộc học Việt Nam",
                "address": "Đường Nguyễn Văn Huyên, Cầu Giấy, Hà Nội",
                "opening_hours": "Tu-Su 08:30-17:30",
                "destination_name": "Hà Nội",
                "osm_source_id": "way/123456",
            }
        ),
    ), patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_photos._fetch_db_place_photo_row",
        new=AsyncMock(return_value=sample_db_row),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new=AsyncMock(return_value={"response": "OK", "tool_calls": []}),
    ):
        res = client.post(
            "/chat",
            json={
                "message": prompt,
                "session_id": "sess-photo-1",
                "place_id": ETHNOLOGY_MUSEUM_ID,
                "place_name": "Bảo tàng Dân tộc học Việt Nam",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert "search_poi_verified_photos" in body["tools_used"]
    assert body["photo_status"] == "ok"
    assert body["photo_place_id"] == ETHNOLOGY_MUSEUM_ID
    assert body["photo_place_name"] == "Bảo tàng Dân tộc học Việt Nam"
    assert len(body["photos"]) == 3
    for idx, p in enumerate(body["photos"], start=1):
        assert p["image_url"] == f"https://upload.wikimedia.org/wikipedia/commons/sample{idx}.jpg"
        assert p["caption"]
        assert p["source_name"]
        assert p["source_url"].startswith("https://")
        assert p["place_id"] == ETHNOLOGY_MUSEUM_ID


def test_open_poi_without_verified_photos_returns_exact_empty_message():
    empty_db_row = {
        "id": BXBD_PLACE_ID,
        "name": "Bánh Xèo Bà Dưỡng",
        "cover_image": None,
        "images": [],
        "destination_name": "Đà Nẵng",
        "source_name": "osm",
        "source_id": "node/4541527689",
        "raw_data": {},
    }

    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_photos._fetch_db_place_photo_row",
        new=AsyncMock(return_value=empty_db_row),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new=AsyncMock(return_value={"response": "OK", "tool_calls": []}),
    ):
        res = client.post(
            "/chat",
            json={
                "message": "Quán này trông thế nào?",
                "session_id": "sess-photo-empty",
                "place_id": BXBD_PLACE_ID,
                "place_name": "Bánh Xèo Bà Dưỡng",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert body["photo_status"] == "empty"
    assert body["photo_place_id"] == BXBD_PLACE_ID
    assert body["photos"] == []
    assert "GoMate chưa có ảnh đã xác minh cho địa điểm này" in body["reply"]


def test_unidentified_place_photo_query_requests_place_selection_first():
    with patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.tools.search_poi_photos.suggest_candidate_places_for_photo_query",
        new=AsyncMock(
            return_value=[
                {
                    "place_id": DA_NANG_MUSEUM_ID,
                    "place_name": "Bảo tàng Đà Nẵng",
                    "city": "Đà Nẵng",
                }
            ]
        ),
    ):
        res = client.post(
            "/chat",
            json={
                "message": "Có ảnh bảo tàng không?",
                "session_id": "sess-no-place",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert body["photo_status"] == "needs_place_selection"
    assert body["photos"] == []
    assert len(body["place_candidates"]) >= 1
    assert "chọn một địa điểm" in body["reply"].lower()


def test_combined_photo_and_video_query_returns_both_card_lists(monkeypatch):
    monkeypatch.setenv("YOUTUBE_API_KEY", "")
    dn_db_row = {
        "id": DA_NANG_MUSEUM_ID,
        "name": "Bảo tàng Đà Nẵng",
        "cover_image": None,
        "images": [
            "https://upload.wikimedia.org/wikipedia/commons/danang_museum_1.jpg",
            "https://upload.wikimedia.org/wikipedia/commons/danang_museum_2.jpg",
        ],
        "destination_name": "Đà Nẵng",
        "source_name": "osm",
        "source_id": "way/1368599361",
        "raw_data": {},
    }

    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_photos._fetch_db_place_photo_row",
        new=AsyncMock(return_value=dn_db_row),
    ), patch(
        "app.tools.search_poi_videos._fetch_db_youtube_poi_videos",
        new=AsyncMock(return_value=[]),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new=AsyncMock(return_value={"response": "OK", "tool_calls": []}),
    ):
        res = client.post(
            "/chat",
            json={
                "message": "Cho tôi xem ảnh và video ở đây",
                "session_id": "sess-combined",
                "place_id": DA_NANG_MUSEUM_ID,
                "place_name": "Bảo tàng Đà Nẵng",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert "search_poi_verified_photos" in body["tools_used"]
    assert "search_poi_experience_videos" in body["tools_used"]
    assert body["photo_status"] == "ok"
    assert len(body["photos"]) == 2
    assert 1 <= len(body["videos"]) <= 3
    assert "ảnh đã xác minh" in body["reply"]
    assert "Video đã chọn" in body["reply"]
