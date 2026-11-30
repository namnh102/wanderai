"""Search POI Verified Photos Tool — Lấy tối đa 3 ảnh đã xác minh theo place_id đang mở từ dữ liệu nguồn."""
from __future__ import annotations

import json
from pathlib import Path
import re
from typing import Any, Dict, List, Optional
import unicodedata
import urllib.parse

import asyncpg

from app.config import settings
from app.services.lo1_poi_provenance import CURATED_LO1_POI_PROVENANCE
from app.tools.base import BaseTool

MAX_VERIFIED_POI_PHOTOS = 3
EMPTY_VERIFIED_PHOTOS_TEXT = "GoMate chưa có ảnh đã xác minh cho địa điểm này"
NEEDS_PLACE_SELECTION_REPLY = (
    "Bạn muốn xem ảnh của địa điểm nào? Vui lòng chọn một địa điểm trước để Wandy hiển thị tối đa 3 ảnh đã xác minh."
)

_PHOTO_QUERY_RE = re.compile(
    r"(xem\s*ảnh|xem\s*anh|xem\s*hình|xem\s*hinh|"
    r"có\s*ảnh|co\s*anh|có\s*hình|co\s*hinh|"
    r"ảnh\s*ở\s*đây|anh\s*o\s*day|ảnh\s*nơi\s*này|anh\s*noi\s*nay|"
    r"ảnh\s*địa\s*điểm|anh\s*dia\s*diem|ảnh\s*thực\s*tế|anh\s*thuc\s*te|"
    r"ảnh\s*bảo\s*tàng|anh\s*bao\s*tang|ảnh\s*quán|anh\s*quan|"
    r"hình\s*ảnh|hinh\s*anh|"
    r"trông\s*thế\s*nào|trong\s*the\s*nao|trông\s*ra\s*sao|trong\s*ra\s*sao|"
    r"nhìn\s*thế\s*nào|nhin\s*the\s*nao|nhìn\s*ra\s*sao|nhin\s*ra\s*sao|"
    r"bên\s*ngoài\s*thế\s*nào|bên\s*trong\s*thế\s*nào|không\s*gian\s*thế\s*nào)",
    re.IGNORECASE,
)

_PILOT_META_CACHE: Optional[Dict[str, Dict[str, Any]]] = None


def _fold_vi(text: str) -> str:
    norm = unicodedata.normalize("NFD", text or "")
    stripped = "".join(ch for ch in norm if unicodedata.category(ch) != "Mn")
    stripped = stripped.replace("đ", "d").replace("Đ", "d").lower()
    return re.sub(r"\s+", " ", stripped).strip()


def is_photo_poi_query(message: str) -> bool:
    """Detect whether the user is asking to view photos or visual appearance of a POI."""
    if not message or not message.strip():
        return False
    if _PHOTO_QUERY_RE.search(message):
        return True
    folded = _fold_vi(message)
    return bool(
        re.search(
            r"\b(xem\s+anh|xem\s+hinh|co\s+anh\b|hinh\s+anh|anh\s+o\s+day|trong\s+the\s+nao|nhin\s+the\s+nao)\b",
            folded,
        )
    )


def _load_pilot_enrichment_map() -> Dict[str, Dict[str, Any]]:
    global _PILOT_META_CACHE
    if _PILOT_META_CACHE is not None:
        return _PILOT_META_CACHE

    ai_service_root = Path(__file__).resolve().parents[2]
    repo_root = ai_service_root.parent.parent
    candidates = (
        repo_root / "data" / "enrichment" / "poi_enrichment_pilot_60_v1.json",
        Path.cwd() / "data" / "enrichment" / "poi_enrichment_pilot_60_v1.json",
    )
    loaded: Dict[str, Dict[str, Any]] = {}
    for p in candidates:
        if not p.is_file():
            continue
        try:
            parsed = json.loads(p.read_text(encoding="utf-8"))
            for item in parsed.get("items") or []:
                pid = (item.get("place_id") or "").strip()
                if pid:
                    loaded[pid] = item
            break
        except Exception:  # noqa: BLE001
            continue

    _PILOT_META_CACHE = loaded
    return loaded


def _clean_wikimedia_caption(raw_title: Optional[str], place_name: str, index_1: int) -> str:
    """Turn a raw Commons filename (e.g. 'File:Bao tang Da Nang 01.jpg') into a concise caption."""
    if raw_title:
        cleaned = raw_title.strip()
        if cleaned.lower().startswith("file:"):
            cleaned = cleaned[5:].strip()
        cleaned = re.sub(r"\.[a-zA-Z0-9]{2,5}$", "", cleaned)
        cleaned = cleaned.replace("_", " ").strip(" -–—")
        # Remove trailing camera/DSC serial suffixes if overly technical
        cleaned = re.sub(r"\s*[-–]\s*DSC\d+.*$", "", cleaned, flags=re.IGNORECASE).strip()
        if len(cleaned) >= 4:
            if len(cleaned) > 85:
                cleaned = cleaned[:82].rstrip() + "..."
            return cleaned
    return f"{place_name} — Ảnh tư liệu xác minh #{index_1}"


def _is_safe_http_url(raw_url: Optional[str]) -> bool:
    if not raw_url:
        return False
    u = raw_url.strip()
    if not (u.startswith("https://") or u.startswith("http://")):
        return False
    parsed = urllib.parse.urlparse(u)
    return bool(parsed.netloc)


async def _fetch_db_place_photo_row(place_id: str) -> Optional[Dict[str, Any]]:
    """Fetch verified place images & provenance from PostgreSQL (`places` + `place_sources`)."""
    if not place_id:
        return None
    try:
        conn = await asyncpg.connect(settings.DATABASE_URL, timeout=3.0)
        try:
            row = await conn.fetchrow(
                """
                SELECT p.id::text AS id,
                       p.name,
                       p.cover_image,
                       p.images,
                       d.name AS destination_name,
                       ps.source_name,
                       ps.source_id,
                       ps.raw_data
                FROM places p
                LEFT JOIN destinations d ON d.id = p.destination_id
                INNER JOIN place_sources ps ON ps.place_id = p.id
                WHERE p.id = $1::uuid
                  AND p.deleted_at IS NULL
                ORDER BY CASE WHEN ps.source_name = 'osm' THEN 0 ELSE 1 END, ps.created_at ASC
                LIMIT 1
                """,
                place_id,
            )
            if not row:
                return None
            return dict(row)
        finally:
            await conn.close()
    except Exception:  # noqa: BLE001
        return None


async def suggest_candidate_places_for_photo_query(
    message: str, limit: int = 4
) -> List[Dict[str, Optional[str]]]:
    """Return up to `limit` verified candidate POIs when the user asks for photos without an active place."""
    folded = _fold_vi(message)
    category_hint: Optional[str] = None
    if "bao tang" in folded or "museum" in folded:
        category_hint = "bao tang"
    elif any(k in folded for k in ("quan", "an", "banh", "ca phe", "cafe", "nha hang")):
        category_hint = "quan"
    elif any(k in folded for k in ("chua", "den")):
        category_hint = "chua"
    elif any(k in folded for k in ("bien", "bai tam")):
        category_hint = "bien"

    # Try live PostgreSQL verified places first (prioritizing POIs that have verified images or match hint)
    try:
        conn = await asyncpg.connect(settings.DATABASE_URL, timeout=3.0)
        try:
            rows = await conn.fetch(
                """
                SELECT p.id::text AS place_id,
                       p.name AS place_name,
                       d.name AS city,
                       c.name AS category_name,
                       COALESCE(cardinality(p.images), 0) AS image_count,
                       p.cover_image
                FROM places p
                LEFT JOIN destinations d ON d.id = p.destination_id
                LEFT JOIN place_categories c ON c.id = p.category_id
                WHERE p.deleted_at IS NULL
                  AND EXISTS (SELECT 1 FROM place_sources ps WHERE ps.place_id = p.id)
                ORDER BY COALESCE(cardinality(p.images), 0) DESC, p.name ASC
                LIMIT 80
                """
            )
            matched: List[Dict[str, Optional[str]]] = []
            others: List[Dict[str, Optional[str]]] = []
            for r in rows:
                pname = (r["place_name"] or "").strip()
                cat = (r["category_name"] or "").strip().lower()
                fp = _fold_vi(pname)
                entry = {
                    "place_id": r["place_id"],
                    "place_name": pname,
                    "city": (r["city"] or "").strip() or None,
                }
                if category_hint == "bao tang" and ("bao tang" in fp or cat in ("museum", "culture")):
                    matched.append(entry)
                elif category_hint == "quan" and (
                    cat in ("restaurant", "cafe", "food") or "quan" in fp or "banh" in fp
                ):
                    matched.append(entry)
                elif category_hint == "chua" and (
                    cat in ("temple", "pagoda") or "chua" in fp or "den" in fp
                ):
                    matched.append(entry)
                elif category_hint == "bien" and (cat == "beach" or "bien" in fp):
                    matched.append(entry)
                else:
                    others.append(entry)
            combined = matched + others
            if combined:
                return combined[:limit]
        finally:
            await conn.close()
    except Exception:  # noqa: BLE001
        pass

    # Offline fallback from curated Lô 16 & pilot manifest
    fallback_candidates: List[Dict[str, Optional[str]]] = []
    for pid, meta in CURATED_LO1_POI_PROVENANCE.items():
        fp = _fold_vi(meta["name"])
        if category_hint == "bao tang" and "bao tang" not in fp:
            continue
        if category_hint == "quan" and "banh" not in fp and "cho" not in fp:
            continue
        fallback_candidates.append(
            {
                "place_id": pid,
                "place_name": meta["name"],
                "city": meta.get("city"),
            }
        )
    if not fallback_candidates:
        for pid, meta in list(CURATED_LO1_POI_PROVENANCE.items())[:limit]:
            fallback_candidates.append(
                {
                    "place_id": pid,
                    "place_name": meta["name"],
                    "city": meta.get("city"),
                }
            )
    return fallback_candidates[:limit]


class SearchPoiPhotosTool(BaseTool):
    name = "search_poi_verified_photos"
    description = (
        "Lay toi da 3 anh da xac minh tu du lieu nguon cho dia diem (POI) dang mo theo place_id. "
        "Moi anh kem chu thich ngan, nguon co the mo va lien ket dieu huong ve dung POI."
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
        },
        "required": ["place_id"],
    }

    async def execute(self, params: Dict[str, Any]) -> Dict[str, Any]:
        place_id = (params.get("place_id") or "").strip()
        fallback_name = (params.get("place_name") or "").strip()

        if not place_id:
            return {
                "status": "NEEDS_PLACE_SELECTION",
                "verified": False,
                "tool": self.name,
                "photo_status": "needs_place_selection",
                "place_id": None,
                "place_name": fallback_name or None,
                "count": 0,
                "photos": [],
            }

        db_row = await _fetch_db_place_photo_row(place_id)
        pilot_map = _load_pilot_enrichment_map()
        pilot_item = pilot_map.get(place_id)
        lo1_seed = CURATED_LO1_POI_PROVENANCE.get(place_id)

        # Fail-closed if place_id is unknown across DB, pilot manifest, and curated Lô 16
        if db_row is None and pilot_item is None and lo1_seed is None:
            return {
                "status": "EMPTY",
                "verified": False,
                "tool": self.name,
                "photo_status": "empty",
                "place_id": place_id,
                "place_name": fallback_name or "Địa điểm này",
                "empty_message": EMPTY_VERIFIED_PHOTOS_TEXT,
                "count": 0,
                "photos": [],
            }

        resolved_name = (
            (db_row.get("name") if db_row else None)
            or (pilot_item.get("name") if pilot_item else None)
            or (lo1_seed.get("name") if lo1_seed else None)
            or fallback_name
            or "Địa điểm"
        ).strip()

        # Default fallback canonical source URL for the POI itself
        default_source_name = "OpenStreetMap"
        default_source_url = ""
        if lo1_seed:
            default_source_name = lo1_seed["primary_source_name"]
            default_source_url = lo1_seed["primary_source_url"]
        if db_row and db_row.get("source_name") == "osm" and db_row.get("source_id"):
            osm_url = f"https://www.openstreetmap.org/{db_row['source_id']}"
            if not default_source_url:
                default_source_url = osm_url
                default_source_name = "OpenStreetMap"
        if pilot_item and pilot_item.get("description_source_url") and not default_source_url:
            default_source_url = str(pilot_item["description_source_url"]).strip()
            default_source_name = "Wikipedia / Wikimedia"

        # Index per-image attributions by image URL
        attr_by_url: Dict[str, Dict[str, Any]] = {}
        if pilot_item:
            for attr in pilot_item.get("image_attributions") or []:
                if isinstance(attr, dict) and attr.get("url"):
                    attr_by_url[str(attr["url"]).strip()] = attr
                    if attr.get("fullUrl"):
                        attr_by_url[str(attr["fullUrl"]).strip()] = attr

        # Collect verified image URLs strictly from source data (DB places.images / cover_image, then pilot manifest)
        raw_urls: List[str] = []
        if db_row is not None:
            db_imgs = db_row.get("images") or []
            if isinstance(db_imgs, list):
                raw_urls.extend(str(u).strip() for u in db_imgs if u)
            if db_row.get("cover_image"):
                raw_urls.append(str(db_row["cover_image"]).strip())
            # Also check OSM raw_data direct `image` tag if present and valid HTTP(S)
            raw_data = db_row.get("raw_data")
            if isinstance(raw_data, str):
                try:
                    raw_data = json.loads(raw_data)
                except Exception:  # noqa: BLE001
                    raw_data = None
            if isinstance(raw_data, dict):
                tags = raw_data.get("tags") if isinstance(raw_data.get("tags"), dict) else raw_data
                if isinstance(tags, dict) and isinstance(tags.get("image"), str):
                    osm_img = tags["image"].strip()
                    if _is_safe_http_url(osm_img):
                        raw_urls.append(osm_img)
        elif pilot_item is not None:
            # Offline unit-test mode when PostgreSQL is mocked/unavailable
            for u in pilot_item.get("images") or []:
                if u:
                    raw_urls.append(str(u).strip())
            if pilot_item.get("cover_image"):
                raw_urls.append(str(pilot_item["cover_image"]).strip())

        deduped_urls: List[str] = []
        seen: set[str] = set()
        for u in raw_urls:
            if not _is_safe_http_url(u) or u in seen:
                continue
            seen.add(u)
            deduped_urls.append(u)
            if len(deduped_urls) >= MAX_VERIFIED_POI_PHOTOS:
                break

        if not deduped_urls:
            return {
                "status": "EMPTY",
                "verified": True,
                "tool": self.name,
                "photo_status": "empty",
                "place_id": place_id,
                "place_name": resolved_name,
                "empty_message": EMPTY_VERIFIED_PHOTOS_TEXT,
                "count": 0,
                "photos": [],
            }

        photos: List[Dict[str, Any]] = []
        for idx, img_url in enumerate(deduped_urls, start=1):
            attr = attr_by_url.get(img_url) or {}
            commons_url = (attr.get("commonsPageUrl") or "").strip()
            lic = (attr.get("license") or "").strip()
            raw_title = (attr.get("title") or "").strip() or None

            if commons_url and _is_safe_http_url(commons_url):
                src_url = commons_url
                src_name = f"Wikimedia Commons ({lic})" if lic else "Wikimedia Commons"
            elif "wikimedia.org" in img_url:
                src_url = default_source_url or img_url
                src_name = f"Wikimedia Commons ({lic})" if lic else "Wikimedia Commons"
            else:
                src_url = default_source_url or img_url
                src_name = default_source_name

            caption = _clean_wikimedia_caption(raw_title, resolved_name, idx)
            photos.append(
                {
                    "image_url": img_url,
                    "caption": caption,
                    "source_name": src_name,
                    "source_url": src_url,
                    "place_id": place_id,
                    "place_name": resolved_name,
                }
            )

        return {
            "status": "OK",
            "verified": True,
            "tool": self.name,
            "photo_status": "ok",
            "place_id": place_id,
            "place_name": resolved_name,
            "count": len(photos),
            "photos": photos[:MAX_VERIFIED_POI_PHOTOS],
        }


def format_poi_photo_reply(photo_result: Dict[str, Any]) -> str:
    """Build concise Vietnamese reply for a photo-only POI query."""
    status = photo_result.get("photo_status")
    place_name = (photo_result.get("place_name") or "địa điểm này").strip()
    photos = list(photo_result.get("photos") or [])[:MAX_VERIFIED_POI_PHOTOS]

    if status == "needs_place_selection":
        return NEEDS_PLACE_SELECTION_REPLY
    if status != "ok" or not photos:
        return f"{EMPTY_VERIFIED_PHOTOS_TEXT} (**{place_name}**). Bạn có thể bấm **Xem địa điểm** để kiểm tra thông tin chi tiết."
    return (
        f"Dưới đây là **{len(photos)} ảnh đã xác minh** từ dữ liệu nguồn của **{place_name}** "
        "(kèm chú thích, nguồn gốc và nút **Xem địa điểm**):"
    )


def format_combined_photo_and_video_reply(
    photo_result: Dict[str, Any],
    video_reply: str,
) -> str:
    """Combine photo and video replies cleanly when the user asks 'Cho tôi xem ảnh và video ở đây'."""
    photo_lead = format_poi_photo_reply(photo_result)
    return f"{photo_lead}\n\n{video_reply}"
