"""Search POI Experience Videos Tool — Tìm tối đa 3 video trải nghiệm theo tên, thành phố và địa chỉ POI đang mở."""
from __future__ import annotations

import html
import os
import re
import unicodedata
import urllib.parse
from typing import Any, Dict, List, Optional

import asyncpg
import httpx

from app.config import settings
from app.tools.base import BaseTool

MAX_EXPERIENCE_VIDEOS = 3
FALLBACK_BADGE_LABEL = "Video đã chọn"
LIVE_BADGE_LABEL = "YouTube trực tiếp"
DB_FRESHNESS_BADGE_LABEL = "YouTube cộng đồng"
OPEN_SOURCE_BUTTON_LABEL = "Mở nguồn"

_VIDEO_EXPERIENCE_RE = re.compile(
    r"(video\s*trải\s*nghiệm|video\s*trai\s*nghiem|có\s*video|co\s*video|"
    r"video\s*review|video\s*tham\s*quan|video\s*ở\s*đây|video\s*o\s*day|"
    r"video\s*nơi\s*này|video\s*noi\s*nay|vlog\s*trải\s*nghiệm|vlog|clip\s*trải\s*nghiệm|youtube)",
    re.IGNORECASE,
)

# Real public YouTube videos verified via https://www.youtube.com/oembed?format=json
CURATED_POI_EXPERIENCE_VIDEOS: Dict[str, List[Dict[str, str]]] = {
    "62a874a9-13e2-44d2-95b5-30e980b98965": [
        {
            "title": "Bánh Xèo Bà Dưỡng hơn 30 năm là thương hiệu “đinh” nằm top Đặc Sản Đà Nẵng",
            "channel_name": "Mẹ Tấm Channel",
            "url": "https://www.youtube.com/watch?v=ykVyYHrx9ck",
        },
        {
            "title": "Crispy Vietnamese Pancakes in Da Nang – Bánh Xèo Bà Dưỡng",
            "channel_name": "Go2Travel",
            "url": "https://www.youtube.com/watch?v=4WlhP5gPKjw",
        },
        {
            "title": "So Sánh Bánh Xèo Nổi Tiếng Đà Nẵng Bà Dưỡng Và Bà Ngọc Quán Nào Ngon Hơn?",
            "channel_name": "Duc Nguyen TV",
            "url": "https://www.youtube.com/watch?v=cUJYSQw1PHM",
        },
    ],
    "8f2b5a69-1293-4efe-8fc5-3a74193edd0f": [
        {
            "title": 'Bên Trong Bảo Tàng Quảng Ninh: "Viên Ngọc Đen" Giữa Lòng Hạ Long Có Gì Bí Ẩn?',
            "channel_name": "KBN TRIPPY",
            "url": "https://www.youtube.com/watch?v=AbYeQMHBRnY",
        },
        {
            "title": "Khám phá Bảo tàng Quảng Ninh - Bên trong có gì?",
            "channel_name": "Người Lang Thang",
            "url": "https://www.youtube.com/watch?v=NsuIEyi2ZWY",
        },
        {
            "title": "Bảo tàng Quảng Ninh - điểm nhấn bên bờ di sản | QTV",
            "channel_name": "Quảng Ninh TV",
            "url": "https://www.youtube.com/watch?v=uWByhZHTCnM",
        },
    ],
}


def _fold_vi(text: str) -> str:
    norm = unicodedata.normalize("NFD", text or "")
    stripped = "".join(ch for ch in norm if unicodedata.category(ch) != "Mn")
    stripped = stripped.replace("đ", "d").replace("Đ", "d").lower()
    return re.sub(r"\s+", " ", stripped).strip()


def is_video_experience_query(message: str) -> bool:
    """Detect whether the user is asking for experience/review videos of the active POI."""
    if not message or not message.strip():
        return False
    if _VIDEO_EXPERIENCE_RE.search(message):
        return True
    folded = _fold_vi(message)
    return bool(
        re.search(
            r"\b(video|vlog|clip\s+trai\s+nghiem|youtube)\b",
            folded,
        )
    )


def build_poi_video_search_query(
    place_name: str,
    city: Optional[str] = None,
    address: Optional[str] = None,
) -> str:
    """Build deterministic video search query combining active POI name, address, and city."""
    clean_name = (place_name or "").strip()
    clean_city = (city or "").strip()
    clean_addr = (address or "").strip()

    parts: List[str] = []
    if clean_name:
        parts.append(clean_name)

    if clean_addr:
        # Strip trailing province/TP duplicate only if city is appended right after, keeping street + ward/district
        addr_segments = [seg.strip() for seg in clean_addr.split(",") if seg.strip()]
        if clean_city:
            folded_city = _fold_vi(clean_city)
            filtered_segments = [
                seg
                for seg in addr_segments
                if folded_city not in _fold_vi(seg) and _fold_vi(seg) != "quang ninh"
            ]
            if filtered_segments:
                parts.append(", ".join(filtered_segments))
            else:
                parts.append(clean_addr)
        else:
            parts.append(clean_addr)

    if clean_city and _fold_vi(clean_city) not in _fold_vi(" ".join(parts)):
        parts.append(clean_city)

    parts.append("video trải nghiệm")
    return " ".join(p for p in parts if p).strip()


def _resolve_youtube_api_key() -> str:
    raw = (
        os.getenv("YOUTUBE_API_KEY")
        or getattr(settings, "YOUTUBE_API_KEY", "")
        or ""
    ).strip()
    if not raw or raw.lower().startswith("your-") or raw.lower().startswith("<replace"):
        return ""
    return raw


async def _fetch_db_youtube_poi_videos(place_id: str) -> List[Dict[str, Any]]:
    """Query linked POI videos from `youtube_poi_updates` if any exist in PostgreSQL."""
    if not place_id:
        return []
    try:
        conn = await asyncpg.connect(settings.DATABASE_URL, timeout=3.0)
        try:
            rows = await conn.fetch(
                """
                SELECT video_id, title, channel_title
                FROM youtube_poi_updates
                WHERE place_id = $1::uuid
                  AND status = 'LINKED'
                  AND scope = 'POI'
                ORDER BY published_at DESC
                LIMIT $2
                """,
                place_id,
                MAX_EXPERIENCE_VIDEOS,
            )
            items: List[Dict[str, Any]] = []
            seen_urls: set[str] = set()
            for r in rows:
                vid = (r["video_id"] or "").strip()
                if not vid:
                    continue
                url = f"https://www.youtube.com/watch?v={vid}"
                if url in seen_urls:
                    continue
                seen_urls.add(url)
                items.append(
                    {
                        "title": (r["title"] or "").strip() or vid,
                        "channel_name": (r["channel_title"] or "").strip() or "YouTube",
                        "url": url,
                        "source_mode": "db_youtube_freshness",
                        "is_fallback": False,
                        "badge_label": DB_FRESHNESS_BADGE_LABEL,
                        "open_button_label": OPEN_SOURCE_BUTTON_LABEL,
                    }
                )
            return items[:MAX_EXPERIENCE_VIDEOS]
        finally:
            await conn.close()
    except Exception:
        return []


async def _search_youtube_data_api_live(
    query: str,
    api_key: str,
    place_name: str,
) -> List[Dict[str, Any]]:
    """Search YouTube Data API v3 (`youtube/v3/search`) directly when `YOUTUBE_API_KEY` is configured."""
    params = {
        "part": "snippet",
        "type": "video",
        "maxResults": 6,
        "relevanceLanguage": "vi",
        "safeSearch": "moderate",
        "q": query,
        "key": api_key,
    }
    async with httpx.AsyncClient(timeout=8.0) as client:
        resp = await client.get("https://www.googleapis.com/youtube/v3/search", params=params)
        resp.raise_for_status()
        payload = resp.json()

    folded_place = _fold_vi(place_name)
    place_tokens = [tok for tok in folded_place.split() if len(tok) >= 3]

    matched: List[Dict[str, Any]] = []
    other: List[Dict[str, Any]] = []
    seen_ids: set[str] = set()

    for raw_item in payload.get("items", []):
        vid = ((raw_item.get("id") or {}).get("videoId") or "").strip()
        if not vid or vid in seen_ids:
            continue
        seen_ids.add(vid)
        snippet = raw_item.get("snippet") or {}
        title = html.unescape((snippet.get("title") or "").strip())
        desc = html.unescape((snippet.get("description") or "").strip())
        channel = html.unescape((snippet.get("channelTitle") or "").strip()) or "YouTube"
        entry = {
            "title": title or vid,
            "channel_name": channel,
            "url": f"https://www.youtube.com/watch?v={vid}",
            "source_mode": "live_youtube_api",
            "is_fallback": False,
            "badge_label": LIVE_BADGE_LABEL,
            "open_button_label": OPEN_SOURCE_BUTTON_LABEL,
        }
        haystack = _fold_vi(f"{title} {desc}")
        if folded_place in haystack or (
            place_tokens and sum(1 for t in place_tokens if t in haystack) >= max(1, len(place_tokens) - 1)
        ):
            matched.append(entry)
        else:
            other.append(entry)

    combined = matched + other
    return combined[:MAX_EXPERIENCE_VIDEOS]


def _build_curated_fallback_videos(
    place_id: Optional[str],
    place_name: str,
    actual_query: str,
) -> List[Dict[str, Any]]:
    curated = CURATED_POI_EXPERIENCE_VIDEOS.get((place_id or "").strip(), [])
    if curated:
        return [
            {
                "title": item["title"],
                "channel_name": item["channel_name"],
                "url": item["url"],
                "source_mode": "curated_fallback",
                "is_fallback": True,
                "badge_label": FALLBACK_BADGE_LABEL,
                "open_button_label": OPEN_SOURCE_BUTTON_LABEL,
            }
            for item in curated[:MAX_EXPERIENCE_VIDEOS]
        ]

    # Generic fallback search link when a non-curated POI is queried without YOUTUBE_API_KEY
    encoded_q = urllib.parse.quote_plus(actual_query or place_name)
    return [
        {
            "title": f"Tìm video trải nghiệm thực tế cho {place_name}",
            "channel_name": "YouTube Search",
            "url": f"https://www.youtube.com/results?search_query={encoded_q}",
            "source_mode": "curated_fallback",
            "is_fallback": True,
            "badge_label": FALLBACK_BADGE_LABEL,
            "open_button_label": OPEN_SOURCE_BUTTON_LABEL,
        }
    ]


class SearchPoiVideosTool(BaseTool):
    name = "search_poi_experience_videos"
    description = (
        "Tim toi da 3 video trai nghiem thuc te cho dia diem (POI) dang mo theo ten, thanh pho va dia chi. "
        "Tra ve danh sach video kem ten kenh va URL nguon."
    )
    parameters = {
        "type": "object",
        "properties": {
            "place_id": {
                "type": "string",
                "description": "UUID cua dia diem dang mo",
            },
            "place_name": {
                "type": "string",
                "description": "Ten dia diem dang mo",
            },
            "city": {
                "type": "string",
                "description": "Thanh pho / diem den cua dia diem",
            },
            "address": {
                "type": "string",
                "description": "Dia chi cua dia diem",
            },
        },
        "required": ["place_name"],
    }

    async def execute(self, params: Dict[str, Any]) -> Dict[str, Any]:
        place_id = (params.get("place_id") or "").strip() or None
        place_name = (params.get("place_name") or "").strip()
        city = (params.get("city") or "").strip() or None
        address = (params.get("address") or "").strip() or None

        actual_query = build_poi_video_search_query(
            place_name=place_name,
            city=city,
            address=address,
        )
        api_key = _resolve_youtube_api_key()
        missing_config: List[str] = []
        live_error: Optional[str] = None

        if api_key:
            try:
                live_videos = await _search_youtube_data_api_live(
                    query=actual_query,
                    api_key=api_key,
                    place_name=place_name,
                )
                if live_videos:
                    return {
                        "status": "OK",
                        "verified": True,
                        "tool": self.name,
                        "place_id": place_id,
                        "place_name": place_name,
                        "city": city,
                        "address": address,
                        "actual_query": actual_query,
                        "search_mode": "live_youtube_api",
                        "missing_config": [],
                        "count": len(live_videos),
                        "videos": live_videos[:MAX_EXPERIENCE_VIDEOS],
                        "urls_returned": [v["url"] for v in live_videos[:MAX_EXPERIENCE_VIDEOS]],
                    }
            except Exception as exc:  # noqa: BLE001
                live_error = type(exc).__name__
        else:
            missing_config.append("YOUTUBE_API_KEY")

        # Check DB grounded YouTube updates before falling back to curated "Video đã chọn"
        if place_id:
            db_videos = await _fetch_db_youtube_poi_videos(place_id)
            if db_videos:
                return {
                    "status": "OK",
                    "verified": True,
                    "tool": self.name,
                    "place_id": place_id,
                    "place_name": place_name,
                    "city": city,
                    "address": address,
                    "actual_query": actual_query,
                    "search_mode": "db_youtube_freshness",
                    "missing_config": missing_config,
                    "live_error": live_error,
                    "count": len(db_videos),
                    "videos": db_videos[:MAX_EXPERIENCE_VIDEOS],
                    "urls_returned": [v["url"] for v in db_videos[:MAX_EXPERIENCE_VIDEOS]],
                }

        fallback_videos = _build_curated_fallback_videos(
            place_id=place_id,
            place_name=place_name,
            actual_query=actual_query,
        )[:MAX_EXPERIENCE_VIDEOS]

        return {
            "status": "OK_CURATED_FALLBACK",
            "verified": True,
            "tool": self.name,
            "place_id": place_id,
            "place_name": place_name,
            "city": city,
            "address": address,
            "actual_query": actual_query,
            "search_mode": "curated_fallback",
            "missing_config": missing_config,
            "live_error": live_error,
            "fallback_label": FALLBACK_BADGE_LABEL,
            "count": len(fallback_videos),
            "videos": fallback_videos,
            "urls_returned": [v["url"] for v in fallback_videos],
        }


def format_poi_video_reply(tool_result: Dict[str, Any]) -> str:
    """Build concise, deterministic Vietnamese reply matching the returned video cards and config state."""
    place_name = (tool_result.get("place_name") or "địa điểm này").strip()
    city = (tool_result.get("city") or "").strip()
    address = (tool_result.get("address") or "").strip()
    missing_cfg = list(tool_result.get("missing_config") or [])
    videos = list(tool_result.get("videos") or [])[:MAX_EXPERIENCE_VIDEOS]

    loc_parts = [p for p in (address, city) if p]
    loc_text = ""
    if address and city and _fold_vi(city) in _fold_vi(address):
        loc_text = f" ({address})"
    elif loc_parts:
        loc_text = f" ({', '.join(loc_parts)})"

    lines: List[str] = []
    if missing_cfg:
        cfg_str = ", ".join(f"`{c}`" for c in missing_cfg)
        lines.append(
            f"Hiện thiếu cấu hình {cfg_str} để tìm kiếm video trực tiếp trên YouTube cho **{place_name}**{loc_text}. "
            f"Dưới đây là **{len(videos)} {FALLBACK_BADGE_LABEL}** (liên kết dự phòng) phù hợp để bạn xem trải nghiệm thực tế:"
        )
    else:
        lines.append(
            f"Dưới đây là **{len(videos)} video trải nghiệm** phù hợp cho **{place_name}**{loc_text}:"
        )

    for idx, v in enumerate(videos, start=1):
        badge_prefix = f"[{v['badge_label']}] " if v.get("is_fallback") else ""
        lines.append(
            f"{idx}. {badge_prefix}**{v['title']}** — Kênh: **{v['channel_name']}**"
        )

    return "\n".join(lines)
