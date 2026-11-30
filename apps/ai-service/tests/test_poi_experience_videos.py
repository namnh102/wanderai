"""Regression tests for POI experience video search, place-switch isolation (Bánh Xèo Bà Dưỡng -> Bảo tàng Quảng Ninh),
live YouTube Data API v3 cap (<=3), and missing YOUTUBE_API_KEY fallback ('Video đã chọn')."""

from unittest.mock import AsyncMock, MagicMock, patch

from fastapi import Request
from fastapi.testclient import TestClient
import pytest

from app.main import app
from app.routers import chat as chat_router
from app.security.internal_auth import InternalPrincipal, require_internal_principal

client = TestClient(app)

BXBD_PLACE_ID = "62a874a9-13e2-44d2-95b5-30e980b98965"
BTQN_PLACE_ID = "8f2b5a69-1293-4efe-8fc5-3a74193edd0f"


@pytest.fixture(autouse=True)
def _override_principal_and_reset_state():
    chat_router._session_active_place.clear()

    async def _bound_principal(request: Request) -> InternalPrincipal:
        body = await request.json() if request.method == "POST" else {}
        return InternalPrincipal(
            user_id="video-test-user",
            bound_session_id=body.get("session_id"),
        )

    app.dependency_overrides[require_internal_principal] = _bound_principal
    try:
        yield
    finally:
        chat_router._session_active_place.clear()
        app.dependency_overrides.pop(require_internal_principal, None)


def test_poi_switch_banh_xeo_ba_duong_to_bao_tang_quang_ninh_fallback_and_trace(monkeypatch):
    """When YOUTUBE_API_KEY is missing, asking 'Có video trải nghiệm ở đây không?' on Bánh Xèo Bà Dưỡng
    then switching to Bảo tàng Quảng Ninh must build query from (name + address + city), report YOUTUBE_API_KEY,
    label fallback items 'Video đã chọn', cap at <=3 videos with channel_name + 'Mở nguồn', and never leak POI 1."""
    monkeypatch.delenv("YOUTUBE_API_KEY", raising=False)
    monkeypatch.setattr("app.tools.search_poi_videos.settings.YOUTUBE_API_KEY", "")

    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_videos._fetch_db_youtube_poi_videos",
        new=AsyncMock(return_value=[]),
    ), patch(
        "app.routers.chat.retrieve_grounding",
        new=AsyncMock(return_value=("", [])),
    ), patch(
        "app.routers.chat.gemini_provider.clear_session"
    ) as mock_clear, patch(
        "app.routers.chat.gemini_provider.chat_with_tools",
        new=AsyncMock(return_value={"response": "OK", "tool_calls": []}),
    ):
        # Turn 1: Bánh Xèo Bà Dưỡng (Đà Nẵng)
        r1 = client.post(
            "/chat",
            json={
                "message": "Có video trải nghiệm ở đây không?",
                "session_id": "sess-video-switch",
                "place_id": BXBD_PLACE_ID,
                "place_name": "Bánh Xèo Bà Dưỡng",
            },
        )
        assert r1.status_code == 200
        b1 = r1.json()
        assert "search_poi_experience_videos" in b1["tools_used"]
        t1 = b1["video_trace"]
        assert t1["place_id"] == BXBD_PLACE_ID
        assert "Bánh Xèo Bà Dưỡng" in t1["actual_query"]
        assert "23 Kiệt 280 Hoàng Diệu" in t1["actual_query"]
        assert "Đà Nẵng" in t1["actual_query"]
        assert t1["tool_called"] == "search_poi_experience_videos"
        assert t1["missing_config"] == ["YOUTUBE_API_KEY"]
        assert 1 <= len(b1["videos"]) <= 3
        assert len(t1["urls_returned"]) == len(b1["videos"])
        assert "YOUTUBE_API_KEY" in b1["reply"]
        assert "Video đã chọn" in b1["reply"]
        for v in b1["videos"]:
            assert v["badge_label"] == "Video đã chọn"
            assert v["open_button_label"] == "Mở nguồn"
            assert v["channel_name"]
            assert v["url"].startswith("https://www.youtube.com/")

        # Turn 2: Switch to Bảo tàng Quảng Ninh (Hạ Long) on same session
        r2 = client.post(
            "/chat",
            json={
                "message": "Có video trải nghiệm ở đây không?",
                "session_id": "sess-video-switch",
                "place_id": BTQN_PLACE_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
        )
        assert r2.status_code == 200
        b2 = r2.json()
        assert mock_clear.call_count == 1
        t2 = b2["video_trace"]
        assert t2["place_id"] == BTQN_PLACE_ID
        assert "Bảo tàng Quảng Ninh" in t2["actual_query"]
        assert "Đường Trần Quốc Nghiễn" in t2["actual_query"]
        assert "Hạ Long" in t2["actual_query"]
        assert "Bánh Xèo Bà Dưỡng" not in t2["actual_query"]
        assert "Bánh Xèo Bà Dưỡng" not in b2["reply"]
        assert 1 <= len(b2["videos"]) <= 3
        assert set(t1["urls_returned"]).isdisjoint(set(t2["urls_returned"]))
        for v in b2["videos"]:
            assert v["badge_label"] == "Video đã chọn"
            assert v["open_button_label"] == "Mở nguồn"
            assert v["channel_name"]


def test_live_youtube_api_mode_caps_at_3_videos_and_clears_missing_config(monkeypatch):
    """When YOUTUBE_API_KEY is configured, SearchPoiVideosTool queries YouTube Data API v3 directly
    and returns at most 3 videos with channel names and no missing_config."""
    monkeypatch.setenv("YOUTUBE_API_KEY", "AIzaSyTestConfiguredLiveKey1234567890")

    fake_yt_payload = {
        "items": [
            {
                "id": {"videoId": f"vid0000000{i}"},
                "snippet": {
                    "title": f"Khám phá Bảo tàng Quảng Ninh tập {i}",
                    "description": "Hạ Long Trần Quốc Nghiễn",
                    "channelTitle": f"Kênh Du Lịch {i}",
                },
            }
            for i in range(1, 6)
        ]
    }

    mock_resp = MagicMock()
    mock_resp.raise_for_status.return_value = None
    mock_resp.json.return_value = fake_yt_payload

    mock_http_client = AsyncMock()
    mock_http_client.get.return_value = mock_resp
    mock_cm = AsyncMock()
    mock_cm.__aenter__.return_value = mock_http_client
    mock_cm.__aexit__.return_value = False

    with patch(
        "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
        new=AsyncMock(return_value=(0, [])),
    ), patch(
        "app.tools.search_poi_videos.httpx.AsyncClient",
        return_value=mock_cm,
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
                "message": "Có video trải nghiệm ở đây không?",
                "session_id": "sess-live-yt",
                "place_id": BTQN_PLACE_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
        )

    assert res.status_code == 200
    body = res.json()
    assert body["video_trace"]["search_mode"] == "live_youtube_api"
    assert body["video_trace"]["missing_config"] == []
    assert len(body["videos"]) == 3
    assert len(body["video_trace"]["urls_returned"]) == 3
    assert "YOUTUBE_API_KEY" not in body["reply"]
    assert body["videos"][0]["channel_name"] == "Kênh Du Lịch 1"
    assert body["videos"][0]["badge_label"] == "YouTube trực tiếp"
