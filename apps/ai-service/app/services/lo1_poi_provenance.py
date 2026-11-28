"""Governed Lô 1 (16 POIs) provenance, verified review count, and missing-field grounding helper for Wandy Chat.

Ensures that when a user asks about a POI (explicitly by name, via `place_id` from PlaceDetailScreen,
or via follow-up pronouns such as "nơi này" within the same chat session):
1. Visitor review questions report the exact trusted review count in PostgreSQL (`0` -> clearly states
   there are currently no customer reviews in the data, forbidding general-knowledge opinion synthesis).
2. Price / opening-hours / source questions state ONLY evidence-backed fields, cite the official source
   + checked date, and explicitly mark missing or unverified items.
"""

from __future__ import annotations

import re
import unicodedata
from typing import Any, Dict, List, Optional, Tuple

import asyncpg

from app.config import settings


def _fold_vi(text: str) -> str:
    norm = unicodedata.normalize("NFD", text or "")
    stripped = "".join(ch for ch in norm if unicodedata.category(ch) != "Mn")
    stripped = stripped.replace("đ", "d").replace("Đ", "d").lower()
    return re.sub(r"\s+", " ", stripped).strip()


def format_checked_date_vi(iso_date: str) -> str:
    m = re.match(r"^(\d{4})-(\d{2})-(\d{2})$", (iso_date or "").strip())
    if not m:
        return iso_date
    return f"{m.group(3)}/{m.group(2)}/{m.group(1)}"


CURATED_LO1_POI_PROVENANCE: Dict[str, Dict[str, Any]] = {
    "ade2140c-7945-4044-b99a-b1a028edce9e": {
        "name": "Vịnh Hạ Long",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long",
        "osm_source_url": "https://www.openstreetmap.org/node/2707025319",
        "address": "Vịnh Hạ Long, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00, điểm tham quan 07:30–17:00; Mùa hè (01/04–31/10): tàu 05:00–20:00, điểm tham quan 07:30–17:30",
        "ticket_price": "Áp dụng vé theo tuyến VHL1–VHL8 (không bán vé điểm lẻ): Ban ngày 70.000đ–600.000đ/người; Lưu trú đêm 500.000đ–750.000đ/người (trẻ <1,2m hoặc <7 tuổi miễn phí 0đ).",
        "missing_or_unverified": [
            "Chi phí thuê tàu tham quan & phí hành khách qua cảng (thu riêng ngoài vé tuyến, phụ thuộc tàu và bến xuất phát)."
        ],
    },
    "8f2b5a69-1293-4efe-8fc5-3a74193edd0f": {
        "name": "Bảo tàng Quảng Ninh",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Cổng thông tin Bảo tàng – Thư viện Quảng Ninh",
        "primary_source_url": "https://baotangthuvienquangninh.vn/vi",
        "osm_source_url": "https://www.openstreetmap.org/node/5395107122",
        "address": "Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Phục vụ ban ngày cả 7 ngày/tuần: Sáng 08:00–12:00, Chiều 13:00–17:00",
        "ticket_price": "Vé điểm độc lập (theo Nghị quyết 131/2018/NQ-HĐND): Người lớn 40.000đ/lượt; Sinh viên/học viên 20.000đ/lượt; Học sinh/trẻ em (7–16 tuổi) 10.000đ/lượt; Trẻ em cao dưới 1,2m: 0đ (miễn phí).",
        "missing_or_unverified": [
            "Khung giờ buổi tối 'Bảo tàng đêm' (17:00–22:00 Thứ Sáu – Chủ Nhật): Chưa xác minh còn áp dụng mùa đông (từng công bố tháng 05/2026 nhưng không còn hiển thị trên trang chủ chính thức khi kiểm tra ngày 27/11/2026).",
            "Mức phí dịch vụ thuyết minh tự động (Audio Guide): Còn thiếu biểu giá chi tiết đã xác minh (thu riêng theo QĐ 167/QĐ).",
            "Số điện thoại liên hệ trực tiếp: Còn thiếu trong dữ liệu hiện có.",
        ],
    },
    "65562a67-84ff-44a0-990d-31917a2a9bd0": {
        "name": "Tháp Đồng Hồ",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "OpenStreetMap",
        "primary_source_url": "https://www.openstreetmap.org/way/674228542",
        "osm_source_url": "https://www.openstreetmap.org/way/674228542",
        "address": None,
        "opening_hours": None,
        "ticket_price": None,
        "missing_or_unverified": [
            "Địa chỉ đường/phường hành chính: Chưa xác minh.",
            "Giờ mở cửa / giờ chiếu sáng: Chưa xác minh.",
            "Giá vé tham quan: Chưa xác minh (không có nguồn chính thức ghi miễn phí hay thu phí; không tự gán 0đ).",
        ],
    },
    "9a979427-a0bb-421d-b75f-2a6ee79b120b": {
        "name": "Động Thiên Cung",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan",
        "osm_source_url": "https://www.openstreetmap.org/node/4730928605",
        "address": "Đảo Đầu Gỗ, Vịnh Hạ Long, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–15/04): 07:30–17:00; Mùa hè (16/04–31/10): 07:30–17:30",
        "ticket_price": "Không bán vé điểm lẻ riêng; thuộc vé Tuyến VHL1 (250.000đ/người), VHL5 (250.000đ/người) hoặc VHL7 (600.000đ/người).",
        "missing_or_unverified": [
            "Chi phí thuê tàu ra đảo & phí qua cảng (thu riêng ngoài vé tuyến)."
        ],
    },
    "9fbcb0b4-27bc-4482-a8e3-8be6e3c72677": {
        "name": "Hang Đầu Gỗ",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan",
        "osm_source_url": "https://www.openstreetmap.org/node/4730928606",
        "address": "Đảo Đầu Gỗ, Vịnh Hạ Long, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–15/04): 07:30–17:00; Mùa hè (16/04–31/10): 07:30–17:30",
        "ticket_price": "Không bán vé điểm lẻ riêng; thuộc vé Tuyến VHL1 (250.000đ/người), VHL5 (250.000đ/người) hoặc VHL7 (600.000đ/người).",
        "missing_or_unverified": [
            "Chi phí thuê tàu ra đảo & phí qua cảng (thu riêng ngoài vé tuyến)."
        ],
    },
    "1a95430d-289d-4663-91b8-ae64ede4f9a4": {
        "name": "Sunworld",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Sun World Ha Long",
        "primary_source_url": "https://sunworld.vn/operations",
        "osm_source_url": "https://www.openstreetmap.org/relation/18623673",
        "address": "09 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Lịch mùa đông (Cáp treo Nữ Hoàng & Đồi Mặt Trời): Thứ 2–Thứ 6 14:00–20:00; Thứ 7–Chủ Nhật 09:00–20:00 (Dragon Park & Water Park tạm đóng mùa đông)",
        "ticket_price": "Cáp treo Nữ Hoàng & Đồi Mặt Trời: Người lớn 380.000đ tại quầy (369.000đ online); Trẻ em (1m–1,4m) 280.000đ tại quầy (272.000đ online); Trẻ <1m: 0đ.",
        "missing_or_unverified": [],
    },
    "871a6ee7-1d46-49bb-957a-ff50260b1f3b": {
        "name": "Ha Long International Cruise Port",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "Cảng tàu khách quốc tế Hạ Long",
        "primary_source_url": "https://halongport.vn/gioi-thieu/",
        "osm_source_url": "https://www.openstreetmap.org/node/7044140886",
        "address": "09 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–31/03): 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00",
        "ticket_price": None,
        "missing_or_unverified": [
            "Phí hành khách qua cảng: Chưa xác minh (trang biểu phí halongport.vn lỗi HTTP 403 ngày 27/11/2026)."
        ],
    },
    "6215446b-2fdd-4014-aacf-23de6e45e264": {
        "name": "Chợ Hạ Long II",
        "city": "Hạ Long",
        "checked_date": "2026-11-27",
        "primary_source_name": "OpenStreetMap",
        "primary_source_url": "https://www.openstreetmap.org/way/673558390",
        "osm_source_url": "https://www.openstreetmap.org/way/673558390",
        "address": None,
        "opening_hours": None,
        "ticket_price": None,
        "missing_or_unverified": [
            "Địa chỉ đường/phường chính thức: Chưa xác minh.",
            "Giờ mở cửa chợ: Chưa xác minh.",
            "Giá vé / phí gửi xe: Chưa xác minh.",
        ],
    },
    "9974ff88-5418-5867-ae49-1b72e0f0861f": {
        "name": "Cầu Rồng",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "Cổng Du lịch TP. Đà Nẵng",
        "primary_source_url": "https://danangfantasticity.com/cac-cay-cau/cau-rong",
        "osm_source_url": "https://www.openstreetmap.org/way/694831926",
        "address": "Cầu Rồng (nối đường Nguyễn Văn Linh – Võ Văn Kiệt), Quận Hải Châu – Sơn Trà, TP. Đà Nẵng",
        "opening_hours": "Cầu lưu thông 24/7; Phun lửa & phun nước lúc 21:00 tối Thứ Sáu, Thứ Bảy, Chủ Nhật và ngày Lễ lớn",
        "ticket_price": "0đ — Miễn phí tham quan và xem phun lửa, phun nước.",
        "missing_or_unverified": [
            "Đề xuất phun lửa thêm tối Thứ Ba & Thứ Tư từ 01/12/2026: Chưa xác minh (chờ phê duyệt chính thức)."
        ],
    },
    "2f202acf-c2bb-526a-9803-aaca142ffdad": {
        "name": "Bãi biển Mỹ Khê",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "Báo Chính phủ & Cổng TP. Đà Nẵng",
        "primary_source_url": "https://baochinhphu.vn/gia-thu-tien-dich-vu-tai-cac-khu-nha-tam-nuoc-ngot-ven-bien-10277983.htm",
        "osm_source_url": "https://www.openstreetmap.org/relation/19000664",
        "address": "Đường Võ Nguyên Giáp, Phường Phước Mỹ, Quận Sơn Trà, TP. Đà Nẵng",
        "opening_hours": "Bãi biển mở 24/7; Trực cứu hộ tắm biển mùa đông (01/10–14/03): 05:00–18:30; Mùa hè (15/03–30/09): 04:30–19:00",
        "ticket_price": "0đ — Miễn phí xuống bãi biển và tắm biển (phí tắm nước ngọt/gửi xe thu riêng).",
        "missing_or_unverified": [],
    },
    "6f758ad7-5685-57b5-9913-d28e15bdb7c5": {
        "name": "Ngũ Hành Sơn",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "BQL Danh thắng Ngũ Hành Sơn",
        "primary_source_url": "https://nguhanhson.org/",
        "osm_source_url": "https://www.openstreetmap.org/relation/8552348",
        "address": "81 Đường Huyền Trân Công Chúa, Phường Hòa Hải, Quận Ngũ Hành Sơn, TP. Đà Nẵng",
        "opening_hours": "07:00–17:00 hàng ngày",
        "ticket_price": "Ngọn Thủy Sơn: Người lớn 40.000đ/lượt, HS–SV 10.000đ/lượt, Trẻ <6 tuổi 0đ (Động Âm Phủ bán riêng: NL 20.000đ; Thang máy: 15.000đ/lượt).",
        "missing_or_unverified": [],
    },
    "a24d48ff-59d6-5e53-af77-36448e60d1cc": {
        "name": "Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "Bảo tàng Điêu khắc Chăm Đà Nẵng",
        "primary_source_url": "https://chammuseum.vn/ve-tham-quan/",
        "osm_source_url": "https://www.openstreetmap.org/way/302872188",
        "address": "02 Đường 2 Tháng 9, Phường Bình Hiên, Quận Hải Châu, TP. Đà Nẵng",
        "opening_hours": "07:00–17:00 hàng ngày",
        "ticket_price": "Vé tiêu chuẩn: 60.000đ/lượt; Ưu đãi (thường trú ĐN & SV): 20.000đ/lượt; Trẻ <16 tuổi & NCT >=60 tuổi: 0đ.",
        "missing_or_unverified": [],
    },
    "5fc0994a-e578-4a25-b375-7f079e6dc3ba": {
        "name": "Chùa Linh Ứng",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "BQL Danh thắng Ngũ Hành Sơn",
        "primary_source_url": "https://nguhanhson.org/",
        "osm_source_url": "https://www.openstreetmap.org/way/1205388457",
        "address": "Ngọn Thủy Sơn, Khu danh thắng Ngũ Hành Sơn (81 Huyền Trân Công Chúa), Phường Hòa Hải, Quận Ngũ Hành Sơn, TP. Đà Nẵng",
        "opening_hours": None,
        "ticket_price": "Chùa không thu vé riêng, nhưng nằm trong khu kiểm soát vé Ngọn Thủy Sơn (Người lớn 40.000đ, HS–SV 10.000đ).",
        "missing_or_unverified": [
            "Giờ đóng/mở chánh điện riêng của chùa: Chưa xác minh (khu Thủy Sơn mở 07:00–17:00)."
        ],
    },
    "987f490f-b1c7-42cf-b92e-300d57fd8d5f": {
        "name": "Sun World Bà Nà Hills",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "Sun World Ba Na Hills",
        "primary_source_url": "https://sunworld.vn/operations",
        "osm_source_url": "https://www.openstreetmap.org/way/359114064",
        "address": "Thôn An Sơn, Xã Hòa Ninh, Huyện Hòa Vang, TP. Đà Nẵng",
        "opening_hours": "08:00–22:00 hàng ngày",
        "ticket_price": "Khách ngoại tỉnh: Người lớn 1.000.000đ, TE/NCT 800.000đ; Thường trú Đà Nẵng: Người lớn 650.000đ, TE/NCT 550.000đ; Trẻ <1m: 0đ.",
        "missing_or_unverified": [],
    },
    "cb6cce60-8270-5f43-b9f7-42de2d7d7da3": {
        "name": "Bảo tàng Đà Nẵng",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "Bảo tàng Đà Nẵng",
        "primary_source_url": "https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/",
        "osm_source_url": "https://www.openstreetmap.org/way/1368599361",
        "address": "31 Đường Trần Phú (tổ hợp 42–44 Bạch Đằng & 31 Trần Phú), Phường Hải Châu, Quận Hải Châu, TP. Đà Nẵng",
        "opening_hours": "08:00–17:00 hàng ngày (mở cả 7 ngày/tuần)",
        "ticket_price": "Vé tiêu chuẩn: 50.000đ/lượt; Ưu đãi (thường trú ĐN/QN & SV): 20.000đ/lượt; Trẻ <16 tuổi & NCT >=60 tuổi: 0đ.",
        "missing_or_unverified": [],
    },
    "62a874a9-13e2-44d2-95b5-30e980b98965": {
        "name": "Bánh Xèo Bà Dưỡng",
        "city": "Đà Nẵng",
        "checked_date": "2026-11-27",
        "primary_source_name": "OpenStreetMap (khảo sát thực địa 30/10/2026)",
        "primary_source_url": "https://www.openstreetmap.org/node/4541527689",
        "osm_source_url": "https://www.openstreetmap.org/node/4541527689",
        "address": "23 Kiệt 280 Hoàng Diệu, Phường Bình Hiên, Quận Hải Châu, TP. Đà Nẵng",
        "opening_hours": "Mo-Su 09:30-21:30",
        "ticket_price": None,
        "missing_or_unverified": [
            "Khoảng giá món ăn năm 2026: Chưa xác minh (bài tổng hợp năm 2015 đã hết hạn giá)."
        ],
    },
}

_FOLDED_NAME_TO_LO1_ID: List[Tuple[str, str]] = sorted(
    [(_fold_vi(v["name"]), pid) for pid, v in CURATED_LO1_POI_PROVENANCE.items()],
    key=lambda kv: len(kv[0]),
    reverse=True,
)

_REVIEW_QUERY_RE = re.compile(
    r"(đánh\s*giá|danh\s*gia|review|nhận\s*xét|nhan\s*xet|cảm\s*nhận|khách\s+từng\s+đi|du\s+khách\s+nói\s+gì)",
    re.IGNORECASE,
)

_PRICE_HOURS_SOURCE_QUERY_RE = re.compile(
    r"(giá\s*vé|gia\s*ve|vé\s+vào|chi\s*phí|bao\s+nhiêu\s+tiền|giờ\s*mở\s*cửa|gio\s*mo\s*cua|mấy\s+giờ|nguồn\s+nào|theo\s+nguồn)",
    re.IGNORECASE,
)


def match_curated_lo1_place_id(
    message: str,
    explicit_place_id: Optional[str] = None,
    explicit_place_name: Optional[str] = None,
    session_place_id: Optional[str] = None,
) -> Optional[str]:
    """Resolve active Lô 16 POI ID from explicit request fields, message text, or active session context."""
    if explicit_place_id and explicit_place_id.strip() in CURATED_LO1_POI_PROVENANCE:
        return explicit_place_id.strip()

    folded_msg = _fold_vi(message)
    for folded_name, pid in _FOLDED_NAME_TO_LO1_ID:
        if folded_name and folded_name in folded_msg:
            return pid

    if explicit_place_name:
        folded_exp = _fold_vi(explicit_place_name)
        for folded_name, pid in _FOLDED_NAME_TO_LO1_ID:
            if folded_name and (folded_name == folded_exp or folded_name in folded_exp):
                return pid

    if session_place_id and session_place_id in CURATED_LO1_POI_PROVENANCE:
        return session_place_id

    return None


async def fetch_trusted_review_stats(place_id: str) -> Tuple[int, List[Dict[str, Any]]]:
    """Query PostgreSQL for real trusted reviews of `place_id`. Falls back safely to (0, []) if DB unavailable in unit tests."""
    try:
        conn = await asyncpg.connect(settings.DATABASE_URL, timeout=3.0)
        try:
            cnt = await conn.fetchval(
                "SELECT count(*)::int FROM reviews WHERE place_id = $1::uuid AND trusted = true AND deleted_at IS NULL",
                place_id,
            )
            rows = await conn.fetch(
                "SELECT rating, content, created_at FROM reviews WHERE place_id = $1::uuid AND trusted = true AND deleted_at IS NULL ORDER BY created_at DESC LIMIT 3",
                place_id,
            )
            return int(cnt or 0), [dict(r) for r in rows]
        finally:
            await conn.close()
    except Exception:
        return 0, []


async def build_lo1_place_grounding(
    place_id: str,
) -> Optional[Dict[str, Any]]:
    """Build structured grounding context, candidate sources, and review count for a Lô 16 POI."""
    seed = CURATED_LO1_POI_PROVENANCE.get(place_id)
    if not seed:
        return None

    review_count, sample_reviews = await fetch_trusted_review_stats(place_id)
    checked_vi = format_checked_date_vi(seed["checked_date"])

    missing_items: List[str] = []
    if review_count == 0:
        missing_items.append(
            "Đánh giá của khách: Hiện chưa có đánh giá của khách trong dữ liệu hệ thống (0 đánh giá)."
        )
    missing_items.extend(seed["missing_or_unverified"])

    lines = [
        f"--- [Hồ sơ dữ kiện đã kiểm chứng của địa điểm: {seed['name']} ({seed['city']})] ---",
        f"- Nguồn chính thức: {seed['primary_source_name']} ({seed['primary_source_url']})",
        f"- Nguồn bản đồ đối chiếu: OpenStreetMap ({seed['osm_source_url']})",
        f"- Ngày kiểm tra dữ liệu: {checked_vi} ({seed['checked_date']})",
    ]
    if seed["address"]:
        lines.append(f"- Địa chỉ (đã xác minh): {seed['address']}")
    else:
        lines.append("- Địa chỉ: Chưa xác minh trong dữ liệu hiện có.")

    if seed["opening_hours"]:
        lines.append(f"- Giờ mở cửa (có bằng chứng): {seed['opening_hours']}")
    else:
        lines.append("- Giờ mở cửa: Chưa có thông tin giờ mở cửa đã xác minh trong dữ liệu hiện có.")

    if seed["ticket_price"]:
        lines.append(f"- Giá vé (có bằng chứng): {seed['ticket_price']}")
    else:
        lines.append("- Giá vé: Chưa có thông tin giá vé đã xác minh trong dữ liệu hiện có (không tự gán 0đ).")

    if review_count == 0:
        lines.append(
            "- Đánh giá của khách trong dữ liệu: 0 đánh giá — Hiện chưa có đánh giá của khách trong dữ liệu. "
            "TUYỆT ĐỐI KHÔNG tự suy diễn, tổng hợp hay bịa nhận xét của du khách từ kiến thức chung."
        )
    else:
        snippets = "; ".join(
            f"({r['rating']}/5) {r['content']}" for r in sample_reviews
        )
        lines.append(f"- Đánh giá xác thực của khách ({review_count} đánh giá): {snippets}")

    if missing_items:
        lines.append("- Các khoản còn thiếu / chưa xác minh (BẮT BUỘC đánh dấu rõ khi người dùng hỏi):")
        for item in missing_items:
            lines.append(f"  * [Còn thiếu / Chưa xác minh] {item}")

    sources: List[str] = []
    for url in (seed["primary_source_url"], seed["osm_source_url"]):
        if url and url not in sources:
            sources.append(url)

    return {
        "place_id": place_id,
        "place_name": seed["name"],
        "checked_date": seed["checked_date"],
        "checked_date_vi": checked_vi,
        "primary_source_name": seed["primary_source_name"],
        "primary_source_url": seed["primary_source_url"],
        "osm_source_url": seed["osm_source_url"],
        "review_count": review_count,
        "ticket_price": seed["ticket_price"],
        "opening_hours": seed["opening_hours"],
        "missing_items": missing_items,
        "context_block": "\n".join(lines),
        "sources": sources,
    }


def enforce_poi_grounding_guardrails(
    message: str,
    reply: str,
    dossier: Optional[Dict[str, Any]],
) -> str:
    """Guarantee strict truthfulness on zero-review questions and source/checked-date/missing-field questions."""
    if not reply or not dossier:
        return reply

    msg = message or ""
    is_review_q = bool(_REVIEW_QUERY_RE.search(msg))
    is_price_hours_q = bool(_PRICE_HOURS_SOURCE_QUERY_RE.search(msg))

    out = reply.strip()

    # Case 1: Customer review question when review_count == 0
    if is_review_q and dossier["review_count"] == 0 and not is_price_hours_q:
        has_honest_no_review = bool(
            re.search(
                r"(chưa\s+có\s+đánh\s+giá|0\s+đánh\s+giá|chưa\s+ghi\s+nhận\s+đánh\s+giá)",
                out,
                re.IGNORECASE,
            )
        )
        if not has_honest_no_review:
            out = (
                f"Đối với **{dossier['place_name']}**, hiện **chưa có đánh giá của khách trong dữ liệu** hệ thống "
                f"(0 đánh giá xác thực tính đến ngày kiểm tra {dossier['checked_date_vi']}). "
                "Vì vậy Wandy không tổng hợp hay suy đoán nhận xét của khách từ nguồn bên ngoài."
            )
        return out

    # Case 2: Price / opening hours / source question -> ensure source, checked date, and missing items are present
    if is_price_hours_q:
        lower = out.lower()
        checked_vi = dossier["checked_date_vi"]
        checked_iso = dossier["checked_date"]
        src_url = dossier["primary_source_url"]

        append_notes: List[str] = []
        if checked_vi not in out and checked_iso not in out:
            append_notes.append(
                f"* **Nguồn & ngày kiểm tra:** {dossier['primary_source_name']} ({src_url}) — Ngày kiểm tra: **{checked_vi}**."
            )
        elif src_url.lower() not in lower and dossier["primary_source_name"].lower() not in lower:
            append_notes.append(
                f"* **Nguồn đối chiếu:** {dossier['primary_source_name']} ({src_url}) — Ngày kiểm tra: **{checked_vi}**."
            )

        has_missing_marker = bool(
            re.search(
                r"(chưa\s+xác\s+minh|còn\s+thiếu|chưa\s+có\s+(?:biểu\s+giá|thông\s+tin|mức\s+phí))",
                out,
                re.IGNORECASE,
            )
        )
        non_review_missing = [
            m for m in dossier["missing_items"] if not m.startswith("Đánh giá của khách:")
        ]
        if non_review_missing and not has_missing_marker:
            formatted_missing = "; ".join(non_review_missing)
            append_notes.append(
                f"* **Khoản còn thiếu / chưa xác minh:** {formatted_missing}"
            )

        if append_notes:
            out = out + "\n\n" + "\n".join(append_notes)

    return out
