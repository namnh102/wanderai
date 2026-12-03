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


def test_wandy_be02_budget_extraction_ignores_tre_em_and_1m2_while_keeping_1tr_controls():
    from app.routers.chat import extract_planning_request_context

    for non_budget_prompt in [
        "Lập lịch chiều nay cho 2 người lớn + 1 trẻ em",
        "Lập lịch chiều nay cho bé cao 1m2",
        "Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, bé cao 1m2",
        "Lập lịch chiều nay cho 2 nguoi lon + 1 tre em, be cao 1m2",
    ]:
        can_plan, ctx = extract_planning_request_context(non_budget_prompt, "")
        assert can_plan is True
        assert ctx["total_budget"] is None, f"Unexpected budget for {non_budget_prompt}: {ctx}"

    for ctrl_prompt in [
        "Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, ngân sách 1 tr",
        "Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, ngân sách 1 triệu",
    ]:
        can_plan, ctx = extract_planning_request_context(ctrl_prompt, "")
        assert can_plan is True
        assert ctx["total_budget"] == 1_000_000


def test_wandy_be03_multi_aspect_query_answers_all_three_fields_and_preserves_photo_only():
    provider = GeminiProvider()
    empty_rag = RetrievalResult(status="empty", context="", chunks=[], sources=[])
    new_day_id = "0180e390-f144-4efc-849e-00eeb6cb3992"
    hoa_lo_id = "0938eb59-ee1c-5879-a798-58b5fdd07bce"

    # 1. Nhà Hàng New Day: missing photos, missing opening hours, missing price -> all 3 stated
    with (
        patch("app.routers.chat.gemini_provider", provider),
        patch("app.routers.chat.retrieve_grounding", new=AsyncMock(return_value=empty_rag)),
        patch(
            "app.services.lo1_poi_provenance.fetch_generic_place_record",
            new=AsyncMock(
                return_value={
                    "id": new_day_id,
                    "name": "Nhà Hàng New Day",
                    "address": "79 Mã Mây, Hoàn Kiếm, Hà Nội",
                    "opening_hours": None,
                    "updated_date": "2026-12-02",
                    "destination_name": "Hà Nội",
                    "osm_source_id": "node/1234567",
                }
            ),
        ),
        patch(
            "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
            new=AsyncMock(return_value=(0, [])),
        ),
        patch(
            "app.tools.search_poi_photos._fetch_db_place_photo_row",
            new=AsyncMock(
                return_value={
                    "id": new_day_id,
                    "name": "Nhà Hàng New Day",
                    "cover_image": None,
                    "images": [],
                    "destination_name": "Hà Nội",
                    "source_name": "osm",
                    "source_id": "node/1234567",
                    "raw_data": {},
                }
            ),
        ),
        patch(
            "app.llm.gemini._client.models.generate_content",
            return_value=type(
                "R",
                (),
                {
                    "candidates": [
                        type(
                            "C",
                            (),
                            {
                                "content": type(
                                    "Cnt",
                                    (),
                                    {"parts": [type("P", (), {"text": "OK", "function_call": None})()]},
                                )()
                            },
                        )()
                    ]
                },
            )(),
        ),
    ):
        res_nd = client.post(
            "/chat",
            json={
                "message": "Cho tôi xem ảnh, giờ mở cửa và bảng giá",
                "session_id": "s-be03-nd",
                "place_id": new_day_id,
                "place_name": "Nhà Hàng New Day",
            },
            headers=_headers(session_id="s-be03-nd"),
        )
        assert res_nd.status_code == 200
        b_nd = res_nd.json()
        assert b_nd["photo_status"] == "empty"
        assert "Hình ảnh thực tế" in b_nd["reply"] and "thiếu ảnh" in b_nd["reply"]
        assert "Giờ mở cửa" in b_nd["reply"] and "thiếu thông tin giờ mở cửa" in b_nd["reply"]
        assert "Bảng giá" in b_nd["reply"] and "thiếu thông tin bảng giá" in b_nd["reply"]

        # Photo-only question still uses concise single-intent photo reply!
        res_photo_only = client.post(
            "/chat",
            json={
                "message": "Cho tôi xem ảnh ở đây",
                "session_id": "s-be03-nd",
                "place_id": new_day_id,
                "place_name": "Nhà Hàng New Day",
            },
            headers=_headers(session_id="s-be03-nd"),
        )
        assert res_photo_only.status_code == 200
        b_po = res_photo_only.json()
        assert "GoMate chưa có ảnh đã xác minh cho địa điểm này" in b_po["reply"]
        assert "Bảng giá" not in b_po["reply"]

    # 2. Partial-data POI (Nhà tù Hỏa Lò): has 3 verified photos + opening hours 08:00–17:00, missing price
    with (
        patch("app.routers.chat.gemini_provider", provider),
        patch("app.routers.chat.retrieve_grounding", new=AsyncMock(return_value=empty_rag)),
        patch(
            "app.services.lo1_poi_provenance.fetch_generic_place_record",
            new=AsyncMock(
                return_value={
                    "id": hoa_lo_id,
                    "name": "Nhà tù Hỏa Lò",
                    "address": "1 Phố Hỏa Lò, Hoàn Kiếm, Hà Nội",
                    "opening_hours": "08:00-17:00",
                    "updated_date": "2026-12-02",
                    "destination_name": "Hà Nội",
                    "osm_source_id": "way/999888",
                }
            ),
        ),
        patch(
            "app.services.lo1_poi_provenance.fetch_trusted_review_stats",
            new=AsyncMock(return_value=(0, [])),
        ),
        patch(
            "app.tools.search_poi_photos._fetch_db_place_photo_row",
            new=AsyncMock(
                return_value={
                    "id": hoa_lo_id,
                    "name": "Nhà tù Hỏa Lò",
                    "cover_image": "https://upload.wikimedia.org/wikipedia/commons/hl1.jpg",
                    "images": [
                        "https://upload.wikimedia.org/wikipedia/commons/hl1.jpg",
                        "https://upload.wikimedia.org/wikipedia/commons/hl2.jpg",
                        "https://upload.wikimedia.org/wikipedia/commons/hl3.jpg",
                    ],
                    "destination_name": "Hà Nội",
                    "source_name": "osm",
                    "source_id": "way/999888",
                    "raw_data": {},
                }
            ),
        ),
        patch(
            "app.llm.gemini._client.models.generate_content",
            return_value=type(
                "R",
                (),
                {
                    "candidates": [
                        type(
                            "C",
                            (),
                            {
                                "content": type(
                                    "Cnt",
                                    (),
                                    {"parts": [type("P", (), {"text": "OK", "function_call": None})()]},
                                )()
                            },
                        )()
                    ]
                },
            )(),
        ),
    ):
        res_hl = client.post(
            "/chat",
            json={
                "message": "Cho tôi xem ảnh, giờ mở cửa và bảng giá",
                "session_id": "s-be03-hl",
                "place_id": hoa_lo_id,
                "place_name": "Nhà tù Hỏa Lò",
            },
            headers=_headers(session_id="s-be03-hl"),
        )
        assert res_hl.status_code == 200
        b_hl = res_hl.json()
        assert b_hl["photo_status"] == "ok"
        assert len(b_hl["photos"]) == 3
        assert "3 ảnh đã xác minh" in b_hl["reply"]
        assert "08:00-17:00" in b_hl["reply"]
        assert "thiếu thông tin bảng giá" in b_hl["reply"]

