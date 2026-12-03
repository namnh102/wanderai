"""Chat Router — AI chat voi Function Calling that su, fail-closed RAG/LLM va session isolation."""
import inspect
import json
import logging
import os
import re
import time
from typing import Any, Dict, List, Optional
import uuid

os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel

from app.security.internal_auth import InternalPrincipal, require_internal_principal
from app.services.chat_llm import LLMProviderError, SessionOwnershipError, gemini_provider
from app.services.lo1_poi_provenance import (
    CURATED_LO1_POI_PROVENANCE,
    _fold_vi,
    build_active_place_grounding,
    build_verified_poi_fallback_reply,
    detect_poi_non_media_aspects,
    enforce_poi_grounding_guardrails,
    format_multi_aspect_poi_media_reply,
    is_alternative_places_query,
    resolve_target_place_selection,
)
from app.services.rag import RAGService, RetrievalResult, RetrievalStatus
from app.tools.calculate_budget import CalculateBudgetTool
from app.tools.get_weather import GetWeatherTool
from app.tools.search_places import SearchPlacesTool
from app.tools.search_poi_photos import (
    MAX_VERIFIED_POI_PHOTOS,
    NEEDS_PLACE_SELECTION_REPLY,
    SearchPoiPhotosTool,
    format_combined_photo_and_video_reply,
    format_poi_photo_reply,
    is_photo_poi_query,
    suggest_candidate_places_for_photo_query,
)
from app.tools.search_poi_videos import (
    MAX_EXPERIENCE_VIDEOS,
    SearchPoiVideosTool,
    format_poi_video_reply,
    is_video_experience_query,
)

logger = logging.getLogger("wanderai.chat")

router = APIRouter(prefix="/chat", tags=["Chat"])

_PHOTO_TOOL = SearchPoiPhotosTool()
_VIDEO_TOOL = SearchPoiVideosTool()

# Production toolset excludes SearchHotelsTool because no verified hotel inventory is connected.
_TOOLS = [
    GetWeatherTool(),
    SearchPlacesTool(),
    CalculateBudgetTool(),
    _PHOTO_TOOL,
    _VIDEO_TOOL,
]


class ChatRequest(BaseModel):
    message: str
    session_id: Optional[str] = None
    user_id: Optional[str] = None
    place_id: Optional[str] = None
    place_name: Optional[str] = None


class ToolCallLog(BaseModel):
    tool: str
    args: dict
    result: Any


class VideoRecommendationItem(BaseModel):
    video_id: Optional[str] = None
    title: str
    channel_name: str
    url: str
    source_mode: str
    is_fallback: bool = False
    badge_label: str
    open_button_label: str = "Mở nguồn"


class VideoSearchTrace(BaseModel):
    place_id: Optional[str] = None
    place_name: str
    city: Optional[str] = None
    address: Optional[str] = None
    actual_query: str
    tool_called: str
    search_mode: str
    missing_config: List[str] = []
    fallback_reason: Optional[str] = None
    provider_response: Optional[Dict[str, Any]] = None
    video_ids_returned: List[str] = []
    urls_returned: List[str] = []


class PhotoRecommendationItem(BaseModel):
    image_url: str
    caption: str
    artist: Optional[str] = None
    license: Optional[str] = None
    source_name: str
    source_url: str
    place_id: str
    place_name: str


class PlaceSelectionCandidate(BaseModel):
    place_id: str
    place_name: str
    city: Optional[str] = None


class ChatResponse(BaseModel):
    reply: str
    session_id: str
    tools_used: List[str] = []
    tool_calls: List[ToolCallLog] = []
    # Candidate source URLs retrieved from the RAG corpus (OpenStreetMap / Wikivoyage) for this query;
    # these represent retrieved context candidates, NOT claim-level verified answer citations (W07 G5=HOLD).
    sources: List[str] = []
    retrieval_status: RetrievalStatus = "ok"
    can_plan_trip: bool = False
    planning_context: Optional[Dict[str, Any]] = None
    videos: List[VideoRecommendationItem] = []
    video_trace: Optional[VideoSearchTrace] = None
    # Optional verified POI photo fields (backward-compatible defaults for older clients & non-photo messages)
    photos: List[PhotoRecommendationItem] = []
    photo_status: Optional[str] = None
    photo_place_id: Optional[str] = None
    photo_place_name: Optional[str] = None
    place_candidates: List[PlaceSelectionCandidate] = []


_rag_service: Optional[RAGService] = None
_session_active_place: Dict[tuple[str, str], Dict[str, Optional[str]]] = {}
_MAX_SESSION_PLACE_ENTRIES = 500


def _bind_session_place(
    user_id: str, session_id: str, selection: Dict[str, Optional[str]]
) -> None:
    key = (user_id, session_id)
    if key not in _session_active_place and len(_session_active_place) >= _MAX_SESSION_PLACE_ENTRIES:
        oldest_key = next(iter(_session_active_place))
        _session_active_place.pop(oldest_key, None)
    _session_active_place[key] = dict(selection)


async def retrieve_grounding(
    message: str,
    place_id: Optional[str] = None,
) -> RetrievalResult:
    """Retrieve verified knowledge with explicit tri-state status (ok | empty | error)."""
    global _rag_service
    try:
        if _rag_service is None:
            _rag_service = RAGService()
        if place_id:
            return await _rag_service.retrieve_with_status(
                message,
                top_k=4,
                place_id=place_id,
            )
        return await _rag_service.retrieve_with_status(message, top_k=4)
    except Exception as e:  # noqa: BLE001
        return RetrievalResult(
            status="error",
            context="",
            chunks=[],
            sources=[],
            error_type=type(e).__name__,
        )


def _normalize_retrieval_result(raw: Any) -> RetrievalResult:
    """Normalize either RetrievalResult or legacy (context, sources) 2-tuple from test mocks."""
    if isinstance(raw, RetrievalResult):
        return raw
    if isinstance(raw, tuple) and len(raw) == 2:
        context, sources = raw
        src_list = list(sources or [])
        ctx_str = context or ""
        status: RetrievalStatus = "ok" if (ctx_str or src_list) else "empty"
        return RetrievalResult(
            status=status,
            context=ctx_str,
            chunks=[],
            sources=src_list,
        )
    return RetrievalResult(
        status="error",
        context="",
        chunks=[],
        sources=[],
        error_type="InvalidRetrievalResultType",
    )


NO_CONTEXT_INSTRUCTION = (
    "Không có dữ liệu truy xuất cho câu hỏi này. Chỉ nêu thông tin thực tế về địa điểm nếu có kết quả tool; "
    "không bịa giờ mở cửa, giá vé hay đánh giá. Nếu thiếu, nói rõ là chưa có thông tin trong dữ liệu hiện có."
)


C4_CHAT_BUDGET_INSTRUCTION = (
    "Quy tắc trình bày ngân sách (C4): Khi lập hoặc tư vấn lịch trình mà có bất kỳ địa điểm/khoản mục nào chưa biết giá "
    "hoặc chưa có thông tin giá xác minh trong dữ liệu, chỉ cộng các khoản đã biết giá và ghi rõ theo mẫu: "
    "\"Đã biết <tổng tiền đã biết>đ; còn khoản chưa xác minh\" (ví dụ: \"Đã biết 80.000đ; còn khoản chưa xác minh\"). "
    "Tuyệt đối KHÔNG lấy tổng ngân sách trừ đi phần đã biết để báo \"còn dư ...\" hay \"số tiền còn lại ...\" như số dư cuối cùng."
)

_VN_WORD_NUMBERS = {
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
    "bay": 7,
    "tám": 8,
    "tam": 8,
    "chín": 9,
    "chin": 9,
    "mười": 10,
    "muoi": 10,
}

_PLANNING_INTENT_RE = re.compile(
    r"(lập\s+(?:giúp\s+(?:tôi|mình)\s+)?(?:một\s+)?lịch|lịch\s*trình|lên\s+lịch|kế\s*hoạch\s*(?:đi|chuyến|tham\s*quan)|đi\s+.+\s+từ\s+\d{1,2}\s*(?:h|:|giờ))",
    re.IGNORECASE,
)


def _format_dot_vnd(amount: int) -> str:
    return f"{amount:,}".replace(",", ".")


def extract_planning_request_context(message: str, reply: str = "") -> tuple[bool, Optional[Dict[str, Any]]]:
    """Deterministically detect itinerary-planning intent and extract party size, time window, budget, and interests."""
    msg = (message or "").strip()
    if not msg:
        return False, None

    has_intent = bool(_PLANNING_INTENT_RE.search(msg))
    if not has_intent and reply:
        has_intent = bool(
            re.search(r"lịch\s*trình", reply, re.IGNORECASE)
            and re.search(r"\b\d{1,2}:\d{2}\s*-\s*\d{1,2}:\d{2}\b", reply)
        )
    if not has_intent:
        return False, None

    lower = msg.lower()

    # 1. Party size & description (supports mixed groups like "2 người lớn + 1 sinh viên" order-independently)
    from app.services.planner_party_pricing import parse_party_composition_from_text

    party_comp = parse_party_composition_from_text(msg)
    party_size: Optional[int] = (
        party_comp.total_size if party_comp.has_any_party_mention else None
    )
    party_description: Optional[str] = (
        party_comp.canonical_description if party_comp.has_any_party_mention else None
    )

    # 2. Time window (e.g., "từ 8h đến 12h", "từ 08:30 đến 12:00")
    time_start: Optional[str] = None
    time_end: Optional[str] = None
    m_time = re.search(
        r"từ\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\s*(?:đến|tới|-)\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?",
        lower,
    )
    if m_time:
        sh, sm, eh, em = (
            int(m_time.group(1)),
            int(m_time.group(2) or 0),
            int(m_time.group(3)),
            int(m_time.group(4) or 0),
        )
        if 0 <= sh <= 23 and 0 <= sm <= 59 and 0 <= eh <= 23 and 0 <= em <= 59:
            time_start = f"{sh:02d}:{sm:02d}"
            time_end = f"{eh:02d}:{em:02d}"

    # 3. Total budget in VND (WANDY-BE-02 Unicode-safe boundaries: never matches "1 trẻ em", "1 tre em", or "bé cao 1m2")
    total_budget: Optional[int] = None
    m_trieu_compound = re.search(
        r"(?<![\w.,/])(\d{1,4})\s*(?:triệu|trieu|tr)\s*(\d{1,2})(?![\w])",
        lower,
    )
    m_trieu = re.search(
        r"(?<![\w.,/])(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:triệu|trieu|tr)(?![\w])",
        lower,
    )
    m_vnd = re.search(
        r"(?<![\w.,/])(\d{1,3}(?:[.,]\d{3})+|\d{5,9})\s*(?:đồng|dong|vnd|vnđ|đ)(?![\w])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))",
        lower,
    )
    m_k = re.search(
        r"(?<![\w.,/])(\d{2,5})\s*(?:nghìn|nghin|ngàn|ngan|k)(?![\w])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))",
        lower,
    )
    if m_trieu_compound:
        whole = int(m_trieu_compound.group(1))
        frac_str = m_trieu_compound.group(2)
        total_budget = int(round((whole + int(frac_str) / (10 ** len(frac_str))) * 1_000_000))
    elif m_trieu:
        total_budget = int(round(float(m_trieu.group(1).replace(",", ".")) * 1_000_000))
    elif m_vnd:
        digits = re.sub(r"[^\d]", "", m_vnd.group(1))
        if digits:
            total_budget = int(digits)
    elif m_k:
        total_budget = int(m_k.group(1)) * 1000

    # 4. Interests
    interests: List[str] = []
    interest_map = [
        (("bảo tàng", "museum"), "museum"),
        (("văn hóa", "lịch sử", "di tích", "chùa", "đền"), "culture"),
        (("biển", "bãi tắm", "đảo"), "beach"),
        (("ẩm thực", "ăn uống", "quán ăn", "đặc sản"), "food"),
        (("thiên nhiên", "núi", "hang động", "vịnh"), "nature"),
        (("chụp ảnh", "check-in", "sống ảo"), "photography"),
        (("chợ", "mua sắm"), "shopping"),
    ]
    for keywords, tag in interest_map:
        if any(kw in lower for kw in keywords) and tag not in interests:
            interests.append(tag)

    return True, {
        "raw_prompt": msg,
        "party_size": party_size,
        "party_description": party_description,
        "time_window_start": time_start,
        "time_window_end": time_end,
        "total_budget": total_budget,
        "interests": interests,
    }


def enforce_c4_chat_budget_presentation(reply: str, planning_ctx: Optional[Dict[str, Any]] = None) -> str:
    """Ensure chat itinerary replies never present misleading remaining surplus when prices are unknown."""
    if not reply:
        return reply

    has_unknown_price = bool(
        re.search(
            r"(chưa\s+biết\s+giá|chưa\s+có\s+(?:thông\s+tin|dữ\s+liệu)\s+giá|chưa\s+xác\s+minh)",
            reply,
            re.IGNORECASE,
        )
    )
    if not has_unknown_price:
        return reply

    surplus_line_re = re.compile(
        r"^[^\n]*(?:còn\s+dư|số\s+tiền\s+còn\s+(?:dư|lại)|tiền\s+dư|ngân\s+sách\s+còn\s+lại)[^\n]*\d[\d.,]*\s*(?:đồng|vnd|vnđ|đ)[^\n]*$",
        re.IGNORECASE | re.MULTILINE,
    )

    # Extract known total if explicitly stated or sum item totals when unambiguous
    known_amount: Optional[int] = None
    budget_val = (planning_ctx or {}).get("total_budget")
    m_surplus_num = surplus_line_re.search(reply)
    if m_surplus_num and isinstance(budget_val, int) and budget_val > 0:
        m_num = re.search(r"(\d{1,3}(?:[.,]\d{3})+|\d{4,9})\s*(?:đồng|vnd|vnđ|đ)", m_surplus_num.group(0), re.IGNORECASE)
        if m_num:
            surplus_digits = int(re.sub(r"[^\d]", "", m_num.group(1)))
            if 0 <= surplus_digits <= budget_val:
                known_amount = budget_val - surplus_digits

    if known_amount is None:
        m_known = re.search(
            r"(?:đã\s+biết|đã\s+xác\s+minh|tổng\s+tiền\s+vé|chi\s+phí\s+cho\s+\d+\s+người\s+lớn)[^\n:]*:\s*\**(\d{1,3}(?:[.,]\d{3})+|\d{4,9})\s*(?:đồng|vnd|vnđ|đ)",
            reply,
            re.IGNORECASE,
        )
        if m_known:
            known_amount = int(re.sub(r"[^\d]", "", m_known.group(1)))

    c4_line = (
        f"* **Tổng hợp chi phí (theo quy tắc C4):** Đã biết {_format_dot_vnd(known_amount)}đ; còn khoản chưa xác minh (chưa đủ căn cứ tính tiền dư cuối cùng)."
        if known_amount is not None
        else "* **Tổng hợp chi phí (theo quy tắc C4):** Còn khoản chưa xác minh giá nên chưa đủ căn cứ tính tiền dư cuối cùng."
    )

    cleaned = surplus_line_re.sub(c4_line, reply)
    if "còn khoản chưa xác minh" not in cleaned.lower() and known_amount is not None:
        cleaned = f"{cleaned.rstrip()}\n\n{c4_line}"
    return cleaned


def build_grounded_message(message: str, context: str) -> str:
    if not context:
        return f"{NO_CONTEXT_INSTRUCTION}\n\n{C4_CHAT_BUDGET_INSTRUCTION}\n\nCâu hỏi của người dùng: {message}"
    return (
        "Dữ liệu truy xuất từ nguồn mở (OpenStreetMap, Wikivoyage). Khi nói về các địa điểm/thông tin có trong dữ liệu này, "
        "chỉ dùng đúng dữ liệu bên dưới; không bịa thêm giờ mở cửa, giá vé hay thông tin không có trong dữ liệu.\n\n"
        f"{C4_CHAT_BUDGET_INSTRUCTION}\n\n"
        f"{context}\n\nCâu hỏi của người dùng: {message}"
    )


@router.post("", response_model=ChatResponse)
async def chat(
    request: ChatRequest,
    raw_request: Request,
    response: Response,
    principal: InternalPrincipal = Depends(require_internal_principal),
):
    """Chat voi AI Wandy — yeu cau xac thuc noi bo, fail-closed khi RAG/LLM loi."""
    t_req_start = time.perf_counter()
    trace_id = (raw_request.headers.get("X-Request-Id") or "").strip() or str(uuid.uuid4())
    response.headers["X-Wandy-Trace-Id"] = trace_id

    if request.user_id is not None and request.user_id != principal.user_id:
        raise HTTPException(
            status_code=403,
            detail="Request user_id does not match authenticated principal.",
        )

    normalized_req_sid = (request.session_id or "").strip()
    normalized_bound_sid = (principal.bound_session_id or "").strip()
    if normalized_req_sid != normalized_bound_sid:
        raise HTTPException(
            status_code=403,
            detail="Request session_id does not match signed assertion session binding.",
        )

    session_id = normalized_req_sid or str(uuid.uuid4())
    session_place_key = (principal.user_id, session_id)
    prior_place = _session_active_place.get(session_place_key)
    resolved_selection = resolve_target_place_selection(
        request.message,
        explicit_place_id=request.place_id,
        explicit_place_name=request.place_name,
        session_place=prior_place,
    )
    place_dossier: Optional[Dict[str, Any]] = None
    if resolved_selection:
        prior_pid = (prior_place or {}).get("place_id")
        prior_pname = (prior_place or {}).get("place_name")
        new_pid = resolved_selection.get("place_id")
        new_pname = resolved_selection.get("place_name")
        switched_place = bool(
            prior_place
            and (
                (prior_pid and new_pid and prior_pid != new_pid)
                or (not prior_pid and prior_pname and new_pname and prior_pname.lower() != new_pname.lower())
            )
        )
        switched_from_name = prior_pname if switched_place else None
        if switched_place:
            # Wipe prior POI turns from LLM memory on the same session_id so old prices/sources never bleed
            try:
                gemini_provider.clear_session(session_id, user_id=principal.user_id)
            except SessionOwnershipError as exc:
                raise HTTPException(
                    status_code=403,
                    detail="Không có quyền truy cập phiên trò chuyện này.",
                ) from exc

        place_dossier = await build_active_place_grounding(
            resolved_selection,
            switched_from_place_name=switched_from_name,
        )
        _bind_session_place(
            principal.user_id,
            session_id,
            {
                "place_id": (place_dossier or {}).get("place_id") or new_pid,
                "place_name": (place_dossier or {}).get("place_name") or new_pname,
            },
        )

    wants_photos = is_photo_poi_query(request.message)
    wants_videos = is_video_experience_query(request.message)
    wants_alternatives = is_alternative_places_query(request.message)
    is_planning_query = bool(_PLANNING_INTENT_RE.search(request.message or ""))
    wants_multi_poi = wants_alternatives or is_planning_query
    active_place_id = (
        (place_dossier or {}).get("place_id") or (resolved_selection or {}).get("place_id")
    )
    scoped_place_id = (
        active_place_id if (active_place_id and not wants_multi_poi) else None
    )

    # When the user asks to view photos ("Cho tôi xem ảnh ở đây", "Quán này trông thế nào?", "Có ảnh bảo tàng không?")
    # without an identified active POI, ask the user to choose a place first instead of guessing.
    if place_dossier is None and wants_photos and not wants_multi_poi:
        candidate_rows = await suggest_candidate_places_for_photo_query(
            request.message, limit=4
        )
        return ChatResponse(
            reply=NEEDS_PLACE_SELECTION_REPLY,
            session_id=session_id,
            tools_used=[],
            tool_calls=[],
            sources=[],
            retrieval_status="empty",
            can_plan_trip=False,
            planning_context=None,
            photos=[],
            photo_status="needs_place_selection",
            place_candidates=[PlaceSelectionCandidate(**c) for c in candidate_rows],
        )

    if place_dossier is not None and (wants_photos or wants_videos) and not wants_multi_poi:
        context = place_dossier["context_block"]
        sources: List[str] = list(place_dossier["sources"])
        effective_retrieval_status: RetrievalStatus = "ok" if sources else "empty"
    else:
        rag_query = (
            f"{place_dossier['place_name']}: {request.message}"
            if (place_dossier and place_dossier["place_name"].lower() not in request.message.lower())
            else request.message
        )
        if scoped_place_id:
            try:
                sig = inspect.signature(retrieve_grounding)
                accepts_place_id = "place_id" in sig.parameters or any(
                    p.kind == inspect.Parameter.VAR_KEYWORD
                    for p in sig.parameters.values()
                )
            except (TypeError, ValueError):
                accepts_place_id = True
            raw_grounding = (
                await retrieve_grounding(rag_query, place_id=scoped_place_id)
                if accepts_place_id
                else await retrieve_grounding(rag_query)
            )
        else:
            raw_grounding = await retrieve_grounding(rag_query)
        grounding = _normalize_retrieval_result(raw_grounding)

        if grounding.status == "error":
            logger.error(
                "[WANDY_CHAT_E2E] trace_id=%s session_id=%s status=503 error_code=RAG_DATABASE_UNAVAILABLE duration_ms=%.2f",
                trace_id,
                session_id,
                round((time.perf_counter() - t_req_start) * 1000, 2),
            )
            raise HTTPException(
                status_code=503,
                detail={
                    "errorCode": "RAG_DATABASE_UNAVAILABLE",
                    "message": "Kho dữ liệu tri thức du lịch tạm thời không khả dụng. Vui lòng thử lại sau.",
                },
            )

        context = grounding.context if grounding.status == "ok" else ""
        rag_sources = list(grounding.sources) if grounding.status == "ok" else []
        sources = []
        effective_retrieval_status = grounding.status

        if place_dossier is not None:
            poi_focus_instruction = (
                f"[ƯU TIÊN ĐÚNG ĐỊA ĐIỂM ĐANG CHỌN: Câu hỏi gắn với '{place_dossier['place_name']}' "
                f"(place_id={place_dossier['place_id']}). Chỉ dùng bằng chứng của đúng địa điểm này; "
                "KHÔNG tự ý gợi ý hay chèn tên quán ăn/địa điểm khác trừ khi người dùng hỏi địa điểm thay thế.]\n"
                if not wants_multi_poi
                else ""
            )
            dossier_ctx = f"{poi_focus_instruction}{place_dossier['context_block']}"
            context = f"{dossier_ctx}\n\n{context}" if context else dossier_ctx
            for src_url in place_dossier["sources"]:
                if src_url not in sources:
                    sources.append(src_url)
            for src_url in rag_sources:
                if src_url not in sources:
                    sources.append(src_url)
            if sources:
                effective_retrieval_status = "ok"
        else:
            sources = rag_sources

    photo_tool_result: Optional[Dict[str, Any]] = None
    video_tool_result: Optional[Dict[str, Any]] = None
    pre_executed_tool_logs: List[ToolCallLog] = []

    if place_dossier is not None and wants_photos and not wants_multi_poi:
        photo_tool_args = {
            "place_id": place_dossier.get("place_id"),
            "place_name": place_dossier["place_name"],
        }
        photo_tool_result = await _PHOTO_TOOL.execute(photo_tool_args)
        pre_executed_tool_logs.append(
            ToolCallLog(
                tool=_PHOTO_TOOL.name,
                args=photo_tool_args,
                result=photo_tool_result,
            )
        )
        photo_ctx_summary = json.dumps(
            {
                "photo_status": photo_tool_result.get("photo_status"),
                "count": photo_tool_result.get("count"),
                "photos": photo_tool_result.get("photos"),
            },
            ensure_ascii=False,
        )
        context = f"{context}\n\n[Kết quả công cụ {_PHOTO_TOOL.name}]:\n{photo_ctx_summary}"

    if place_dossier is not None and wants_videos and not wants_multi_poi:
        video_tool_args = {
            "place_id": place_dossier.get("place_id"),
            "place_name": place_dossier["place_name"],
            "city": place_dossier.get("city"),
            "address": place_dossier.get("address"),
        }
        video_tool_result = await _VIDEO_TOOL.execute(video_tool_args)
        logged_args = {
            **video_tool_args,
            "query": video_tool_result.get("actual_query"),
        }
        pre_executed_tool_logs.append(
            ToolCallLog(
                tool=_VIDEO_TOOL.name,
                args=logged_args,
                result=video_tool_result,
            )
        )
        video_ctx_summary = json.dumps(
            {
                "actual_query": video_tool_result.get("actual_query"),
                "search_mode": video_tool_result.get("search_mode"),
                "missing_config": video_tool_result.get("missing_config"),
                "videos": video_tool_result.get("videos"),
            },
            ensure_ascii=False,
        )
        context = f"{context}\n\n[Kết quả công cụ {_VIDEO_TOOL.name}]:\n{video_ctx_summary}"

    # Keep SearchPlacesTool enabled when no POI is bound OR when the user asks for alternatives / trip itinerary;
    # skip redundant photo/video tool calls when already pre-executed for the active POI.
    if place_dossier is not None:
        excluded_names = set()
        if not wants_multi_poi:
            excluded_names.add("search_places")
        if photo_tool_result is not None:
            excluded_names.add(_PHOTO_TOOL.name)
        if video_tool_result is not None:
            excluded_names.add(_VIDEO_TOOL.name)
        active_tools = [t for t in _TOOLS if t.name not in excluded_names]
    else:
        active_tools = _TOOLS

    fallback_used = False
    fallback_error_code: Optional[str] = None
    t_llm_start = time.perf_counter()
    try:
        result = await gemini_provider.chat_with_tools(
            message=build_grounded_message(request.message, context),
            tools=active_tools,
            session_id=session_id,
            user_id=principal.user_id,
        )
    except SessionOwnershipError as exc:
        raise HTTPException(
            status_code=403,
            detail="Không có quyền truy cập phiên trò chuyện này.",
        ) from exc
    except LLMProviderError as exc:
        llm_ms = round((time.perf_counter() - t_llm_start) * 1000, 2)
        can_use_verified_poi_fallback = bool(
            place_dossier is not None
            and not wants_multi_poi
            and place_dossier.get("place_id")
            and exc.error_code != "MODEL_CONFIG_INVALID"
            and (
                bool((request.place_id or "").strip())
                or prior_place is not None
                or place_dossier.get("place_id") in CURATED_LO1_POI_PROVENANCE
            )
        )
        if can_use_verified_poi_fallback and place_dossier is not None:
            fallback_used = True
            fallback_error_code = exc.error_code
            fallback_text = build_verified_poi_fallback_reply(
                request.message,
                place_dossier,
                error_code=exc.error_code,
            )
            result = {
                "response": fallback_text,
                "tool_calls": [
                    {
                        "tool": "verified_poi_db_fallback",
                        "args": {
                            "place_id": place_dossier.get("place_id"),
                            "checked_date": place_dossier.get("checked_date"),
                            "reason_code": exc.error_code,
                        },
                        "result": {
                            "mode": "verified_db_only",
                            "checked_date": place_dossier.get("checked_date"),
                        },
                    }
                ],
                "persisted": False,
            }
            response.headers["X-Wandy-Fallback-Mode"] = "verified_db_only"
            logger.warning(
                "[WANDY_CHAT_E2E] trace_id=%s session_id=%s place_id=%s status=200_fallback reason=%s llm_ms=%.2f total_ms=%.2f",
                trace_id,
                session_id,
                place_dossier.get("place_id"),
                exc.error_code,
                llm_ms,
                round((time.perf_counter() - t_req_start) * 1000, 2),
            )
        else:
            logger.error(
                "[WANDY_CHAT_E2E] trace_id=%s session_id=%s place_id=%s status=%d error_code=%s retry_after=%s llm_ms=%.2f total_ms=%.2f",
                trace_id,
                session_id,
                (place_dossier or {}).get("place_id"),
                exc.status_code,
                exc.error_code,
                exc.retry_after_seconds,
                llm_ms,
                round((time.perf_counter() - t_req_start) * 1000, 2),
            )
            err_headers = {"X-Wandy-Trace-Id": trace_id}
            if exc.retry_after_seconds is not None and exc.retry_after_seconds > 0:
                err_headers["Retry-After"] = str(exc.retry_after_seconds)
            raise HTTPException(
                status_code=exc.status_code,
                detail=exc.to_structured_detail(),
                headers=err_headers,
            ) from exc

    raw_reply = result["response"]
    if fallback_used:
        can_plan_trip, planning_context = False, None
    else:
        can_plan_trip, planning_context = extract_planning_request_context(
            request.message, raw_reply
        )
    if (
        can_plan_trip
        and isinstance(planning_context, dict)
        and place_dossier is not None
        and place_dossier.get("place_id")
    ):
        dossier_city_fold = _fold_vi(str(place_dossier.get("city") or ""))
        msg_fold = _fold_vi(request.message or "")
        other_cities = [
            c
            for c in ("ha long", "quang ninh", "da nang", "hoi an", "ha noi", "hue", "nha trang", "da lat", "phu quoc")
            if c in msg_fold
            and (not dossier_city_fold or (c not in dossier_city_fold and dossier_city_fold not in c))
        ]
        if dossier_city_fold in ("ha long", "quang ninh"):
            other_cities = [c for c in other_cities if c not in ("ha long", "quang ninh")]
        if not other_cities:
            planning_context["place_id"] = place_dossier["place_id"]
            if place_dossier.get("place_name"):
                planning_context["place_name"] = place_dossier["place_name"]
    reply = enforce_c4_chat_budget_presentation(raw_reply, planning_context)
    reply = enforce_poi_grounding_guardrails(request.message, reply, place_dossier)

    response_photos: List[PhotoRecommendationItem] = []
    response_photo_status: Optional[str] = None
    response_photo_place_id: Optional[str] = None
    response_photo_place_name: Optional[str] = None
    if photo_tool_result is not None:
        raw_photos = list(photo_tool_result.get("photos") or [])[:MAX_VERIFIED_POI_PHOTOS]
        response_photos = [PhotoRecommendationItem(**p) for p in raw_photos]
        response_photo_status = photo_tool_result.get("photo_status")
        response_photo_place_id = photo_tool_result.get("place_id")
        response_photo_place_name = photo_tool_result.get("place_name")

    non_media_aspects = detect_poi_non_media_aspects(request.message)
    has_non_media_aspect = any(non_media_aspects.values())

    response_videos: List[VideoRecommendationItem] = []
    response_video_trace: Optional[VideoSearchTrace] = None
    if video_tool_result is not None:
        video_reply_text = format_poi_video_reply(video_tool_result)
        if has_non_media_aspect and place_dossier is not None:
            reply = format_multi_aspect_poi_media_reply(
                request.message,
                place_dossier,
                photo_result=photo_tool_result,
                video_reply_text=video_reply_text,
            )
        elif photo_tool_result is not None:
            reply = format_combined_photo_and_video_reply(
                photo_tool_result, video_reply_text
            )
        else:
            reply = video_reply_text
        raw_vids = list(video_tool_result.get("videos") or [])[:MAX_EXPERIENCE_VIDEOS]
        response_videos = [VideoRecommendationItem(**v) for v in raw_vids]
        response_video_trace = VideoSearchTrace(
            place_id=video_tool_result.get("place_id"),
            place_name=video_tool_result.get("place_name") or "",
            city=video_tool_result.get("city"),
            address=video_tool_result.get("address"),
            actual_query=video_tool_result.get("actual_query") or "",
            tool_called=_VIDEO_TOOL.name,
            search_mode=video_tool_result.get("search_mode") or "curated_fallback",
            missing_config=list(video_tool_result.get("missing_config") or []),
            fallback_reason=video_tool_result.get("fallback_reason"),
            provider_response=video_tool_result.get("provider_response"),
            video_ids_returned=list(video_tool_result.get("video_ids_returned") or [])[:MAX_EXPERIENCE_VIDEOS],
            urls_returned=list(video_tool_result.get("urls_returned") or [])[:MAX_EXPERIENCE_VIDEOS],
        )
        logger.info(
            "[WANDY_VIDEO_TRACE] %s",
            json.dumps(response_video_trace.model_dump(), ensure_ascii=False),
        )
    elif photo_tool_result is not None:
        if has_non_media_aspect and place_dossier is not None:
            reply = format_multi_aspect_poi_media_reply(
                request.message,
                place_dossier,
                photo_result=photo_tool_result,
            )
        else:
            reply = format_poi_photo_reply(photo_tool_result)

    raw_tool_calls = result.get("tool_calls", [])

    tool_logs = pre_executed_tool_logs + [
        ToolCallLog(
            tool=tc["tool"],
            args=tc.get("args", {}),
            result=tc.get("result"),
        )
        for tc in raw_tool_calls
    ]
    tools_used = [tl.tool for tl in tool_logs]

    return ChatResponse(
        reply=reply,
        session_id=session_id,
        tools_used=tools_used,
        tool_calls=tool_logs,
        sources=sources,
        retrieval_status=effective_retrieval_status,
        can_plan_trip=can_plan_trip,
        planning_context=planning_context,
        videos=response_videos,
        video_trace=response_video_trace,
        photos=response_photos,
        photo_status=response_photo_status,
        photo_place_id=response_photo_place_id,
        photo_place_name=response_photo_place_name,
    )


@router.delete("/{session_id}")
async def clear_chat(
    session_id: str,
    user_id: Optional[str] = Query(default=None),
    principal: InternalPrincipal = Depends(require_internal_principal),
):
    """Xoa lich su chat — chi cho phep chu so huu session xoa."""
    if user_id is not None and user_id != principal.user_id:
        raise HTTPException(
            status_code=403,
            detail="Query user_id does not match authenticated principal.",
        )
    normalized_path_sid = (session_id or "").strip()
    normalized_bound_sid = (principal.bound_session_id or "").strip()
    if not normalized_path_sid or normalized_bound_sid != normalized_path_sid:
        raise HTTPException(
            status_code=403,
            detail="Path session_id does not match signed assertion session binding.",
        )

    try:
        gemini_provider.clear_session(session_id, user_id=principal.user_id)
        _session_active_place.pop((principal.user_id, normalized_path_sid), None)
    except SessionOwnershipError as exc:
        raise HTTPException(
            status_code=403,
            detail="Không có quyền xóa phiên trò chuyện này.",
        ) from exc

    return {"message": "Chat history cleared"}
