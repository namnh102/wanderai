"""Regression tests for Wandy structured error codes, retry bounds, and bounded verified-POI fallback."""
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient
import pytest

from app.main import app
from app.security.internal_auth import (
    INTERNAL_ASSERTION_HEADER,
    create_internal_assertion,
)
from app.services.chat_llm import GeminiProvider
from app.services.rag import RetrievalResult

client = TestClient(app)

TEST_SECRET = "wandy-fix-test-internal-secret-9876543210!!"
BTQN_ID = "8f2b5a69-1293-4efe-8fc5-3a74193edd0f"
BA_DUONG_ID = "62a874a9-13e2-44d2-95b5-30e980b98965"
CHO_HL2_ID = "509c0020-3459-4ab4-8d0c-543912e30329"


@pytest.fixture(autouse=True)
def _env_setup(monkeypatch):
    monkeypatch.setenv("AI_INTERNAL_AUTH_SECRET", TEST_SECRET)
    monkeypatch.setenv("JWT_SECRET", "distinct-jwt-secret-key-for-testing-123456")
    monkeypatch.setenv("JWT_REFRESH_SECRET", "distinct-jwt-refresh-secret-for-test-123456")
    yield


def _headers(user_id: str = "u-qa-1", session_id: str = "s-qa-1") -> dict[str, str]:
    tok = create_internal_assertion(
        user_id=user_id,
        action="POST:/chat",
        session_id=session_id,
        secret=TEST_SECRET,
        ttl_seconds=120,
    )
    return {INTERNAL_ASSERTION_HEADER: tok, "X-Request-Id": "trace-unit-001"}


@pytest.mark.parametrize(
    "exc_to_raise,expected_status,expected_code,expected_retry_after",
    [
        (
            RuntimeError("429 RESOURCE_EXHAUSTED: Quota exceeded. Please retry in 34.2s."),
            429,
            "PROVIDER_RATE_LIMITED",
            35,
        ),
        (
            RuntimeError("429 RESOURCE_EXHAUSTED: Quota exceeded"),
            429,
            "PROVIDER_RATE_LIMITED",
            None,
        ),
        (
            RuntimeError("404 NOT_FOUND: models/gemini-2.5-flash-lite is no longer available"),
            502,
            "MODEL_CONFIG_INVALID",
            None,
        ),
        (
            RuntimeError("503 UNAVAILABLE: This model is currently experiencing high demand"),
            503,
            "PROVIDER_OVERLOADED",
            None,
        ),
        (
            TimeoutError("Request timed out waiting for model"),
            503,
            "PROVIDER_TIMEOUT",
            None,
        ),
    ],
)
def test_open_ended_chat_returns_distinct_structured_error_codes_and_truthful_retry_after(
    exc_to_raise, expected_status, expected_code, expected_retry_after
):
    provider = GeminiProvider()
    empty_rag = RetrievalResult(status="empty", context="", chunks=[], sources=[])
    with (
        patch("app.routers.chat.gemini_provider", provider),
        patch("app.routers.chat.retrieve_grounding", new=AsyncMock(return_value=empty_rag)),
        patch("app.llm.gemini._client.models.generate_content", side_effect=exc_to_raise),
    ):
        res = client.post(
            "/chat",
            json={
                "message": "Tôi có một buổi chiều ở Hà Nội, nên đi đâu?",
                "session_id": "s-qa-1",
            },
            headers=_headers(),
        )

    assert res.status_code == expected_status
    detail = res.json()["detail"]
    assert detail["errorCode"] == expected_code
    assert res.headers.get("X-Wandy-Trace-Id") == "trace-unit-001"
    if expected_retry_after is not None:
        assert detail["retryAfterSeconds"] == expected_retry_after
        assert res.headers.get("Retry-After") == str(expected_retry_after)
    else:
        assert "retryAfterSeconds" not in detail
        assert "Retry-After" not in res.headers


@pytest.mark.anyio
async def test_retry_cap_bounds_503_to_max_two_attempts_and_zero_retries_on_429(monkeypatch):
    monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
    monkeypatch.setenv("CHAT_LLM_MAX_ATTEMPTS", "5")  # capped at 2 internally
    provider = GeminiProvider()

    calls_503 = 0

    def _fail_503(*_a, **_kw):
        nonlocal calls_503
        calls_503 += 1
        raise RuntimeError("503 UNAVAILABLE: high demand")

    with (
        patch("app.services.chat_llm.asyncio.sleep", new=AsyncMock()),
        patch("app.llm.gemini._client.models.generate_content", side_effect=_fail_503),
    ):
        with pytest.raises(Exception) as exc_info:
            await provider.chat_with_tools(
                message="Xin chào", tools=[], session_id="s-cap-503", user_id="u1"
            )
        assert exc_info.value.error_code == "PROVIDER_OVERLOADED"
        assert calls_503 == 2

    calls_429 = 0

    def _fail_429(*_a, **_kw):
        nonlocal calls_429
        calls_429 += 1
        raise RuntimeError("429 RESOURCE_EXHAUSTED")

    with (
        patch("app.services.chat_llm.asyncio.sleep", new=AsyncMock()),
        patch("app.llm.gemini._client.models.generate_content", side_effect=_fail_429),
    ):
        with pytest.raises(Exception) as exc_info2:
            await provider.chat_with_tools(
                message="Xin chào", tools=[], session_id="s-cap-429", user_id="u1"
            )
        assert exc_info2.value.error_code == "PROVIDER_RATE_LIMITED"
        assert calls_429 == 1


def test_verified_poi_bounded_fallback_returns_only_provenance_facts_when_llm_overloaded():
    provider = GeminiProvider()
    ok_rag = RetrievalResult(status="empty", context="", chunks=[], sources=[])

    with (
        patch("app.routers.chat.gemini_provider", provider),
        patch("app.routers.chat.retrieve_grounding", new=AsyncMock(return_value=ok_rag)),
        patch(
            "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
            new=AsyncMock(return_value=(0, [])),
        ),
        patch(
            "app.llm.gemini._client.models.generate_content",
            side_effect=RuntimeError("503 UNAVAILABLE: high demand"),
        ),
    ):
        # 1. Bảo tàng Quảng Ninh -> verified price 40.000đ + checked date 27/11/2026
        r_btqn = client.post(
            "/chat",
            json={
                "message": "Bảo tàng mở cửa mấy giờ và giá vé bao nhiêu?",
                "session_id": "s-fb-1",
                "place_id": BTQN_ID,
                "place_name": "Bảo tàng Quảng Ninh",
            },
            headers=_headers(session_id="s-fb-1"),
        )
        assert r_btqn.status_code == 200
        assert r_btqn.headers.get("X-Wandy-Fallback-Mode") == "verified_db_only"
        b1 = r_btqn.json()
        assert "27/11/2026" in b1["reply"]
        assert "40.000đ" in b1["reply"]
        assert b1["can_plan_trip"] is False
        assert "verified_poi_db_fallback" in b1["tools_used"]

        # 2. Bánh Xèo Bà Dưỡng 21:15 -> dual hours 21:00 & 21:30 preserved!
        r_bd = client.post(
            "/chat",
            json={
                "message": "21:15 còn ăn được không?",
                "session_id": "s-fb-2",
                "place_id": BA_DUONG_ID,
                "place_name": "Bánh Xèo Bà Dưỡng",
            },
            headers=_headers(session_id="s-fb-2"),
        )
        assert r_bd.status_code == 200
        b2 = r_bd.json()
        assert "21:00" in b2["reply"] and "21:30" in b2["reply"]
        assert "chưa thể khẳng định chắc chắn" in b2["reply"].lower()

        # 3. Chợ Hạ Long II -> unverified price explicitly stated, never 0đ!
        r_hl2 = client.post(
            "/chat",
            json={
                "message": "Giá vé vào chợ bao nhiêu?",
                "session_id": "s-fb-3",
                "place_id": CHO_HL2_ID,
                "place_name": "Chợ Hạ Long II",
            },
            headers=_headers(session_id="s-fb-3"),
        )
        assert r_hl2.status_code == 200
        b3 = r_hl2.json()
        assert "chưa xác minh" in b3["reply"].lower()
