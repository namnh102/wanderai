"""Governed Lô 1 (16 POIs) & generic verified-POI provenance, review count, and place-switch isolation for Wandy Chat.

Ensures that:
1. When a user switches from POI A (e.g. Bảo tàng Quảng Ninh) to ANY POI B (whether in Lô 16 like Tháp Đồng Hồ
   or any non-Lô-16 POI in PostgreSQL), POI B strictly overrides the active place context so zero museum prices,
   sources, or facts bleed into Turn 2.
2. Visitor review questions report the exact trusted review count in PostgreSQL (`0` -> clearly states
   there are currently no customer reviews in the data).
3. Price / opening-hours / source questions state ONLY evidence-backed fields; when a POI has no verified price,
   Wandy explicitly states that there is no verified ticket price in the current data (never inventing 0đ or
   reusing a previous POI's price).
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
        "checked_date": "2026-12-02",
        "primary_source_name": "Cổng TTĐT tỉnh Quảng Ninh & Báo Quảng Ninh",
        "primary_source_url": "https://quangninh.gov.vn",
        "osm_source_url": "https://www.openstreetmap.org/way/674228542",
        "address": "Vòng xuyến ngã năm Trần Hưng Đạo – Lê Thánh Tông – 25/4, Phường Bạch Đằng, TP. Hạ Long, Quảng Ninh",
        "opening_hours": None,
        "ticket_price": None,
        "missing_or_unverified": [
            "Giờ mở cửa / lịch bật đèn LED & đài phun nước buổi tối: Chưa xác minh (chưa có văn bản chính thức công bố khung giờ vận hành cố định hàng ngày).",
            "Giá vé tham quan: Chưa xác minh (công trình công cộng ngoài trời không có quầy bán vé nhưng chưa có văn bản quy chế ghi biểu giá 0đ; không tự gán 0đ).",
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
        "checked_date": "2026-12-02",
        "primary_source_name": "Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongport.vn/gioi-thieu/",
        "osm_source_url": "https://www.openstreetmap.org/node/7044140886",
        "address": "Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)",
        "ticket_price": None,
        "missing_or_unverified": [
            "Phí hành khách qua cảng & giá thuê tàu: Chưa xác minh (thu riêng ngoài vé tuyến VHL1–VHL8; trang biểu phí halongport.vn lỗi HTTP 403 ngày 02/12/2026)."
        ],
    },
    "13317b2d-7b15-40e5-8a3d-63c80425ae8e": {
        "name": "Cảng tàu khách quốc tế Hạ Long",
        "city": "Hạ Long",
        "checked_date": "2026-12-02",
        "primary_source_name": "Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongport.vn/gioi-thieu/",
        "osm_source_url": "https://www.openstreetmap.org/node/12759133301",
        "address": "Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)",
        "ticket_price": None,
        "missing_or_unverified": [
            "Phí hành khách qua cảng & giá thuê tàu: Chưa xác minh (thu riêng ngoài vé tuyến VHL1–VHL8; trang biểu phí halongport.vn lỗi HTTP 403 ngày 02/12/2026)."
        ],
    },
    "0118b23e-ed95-4fc4-b26a-74b761e3eb6f": {
        "name": "Cảng tàu khách quốc tế Hạ Long",
        "city": "Hạ Long",
        "checked_date": "2026-12-02",
        "primary_source_name": "Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long",
        "primary_source_url": "https://halongport.vn/gioi-thieu/",
        "osm_source_url": "https://www.openstreetmap.org/node/14053384506",
        "address": "Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)",
        "ticket_price": None,
        "missing_or_unverified": [
            "Phí hành khách qua cảng & giá thuê tàu: Chưa xác minh (thu riêng ngoài vé tuyến VHL1–VHL8; trang biểu phí halongport.vn lỗi HTTP 403 ngày 02/12/2026)."
        ],
    },
    "6215446b-2fdd-4014-aacf-23de6e45e264": {
        "name": "Chợ Hạ Long II",
        "city": "Hạ Long",
        "checked_date": "2026-12-02",
        "primary_source_name": "Cổng TTĐT tỉnh Quảng Ninh, Báo Quảng Ninh & OpenStreetMap",
        "primary_source_url": "https://baoquangninh.vn",
        "osm_source_url": "https://www.openstreetmap.org/way/673558390",
        "address": "Khu vực ngã tư Loong Toòng (giáp phố Tô Hiến Thành – Lê Lợi), Phường Hồng Gai (trước là P. Yết Kiêu / Trần Hưng Đạo), Quảng Ninh",
        "opening_hours": None,
        "ticket_price": None,
        "missing_or_unverified": [
            "Giờ mở cửa chợ: Chưa xác minh (Ban quản lý chợ chưa công bố khung giờ đóng/mở trực tuyến chính thức).",
            "Giá vé / phí gửi xe: Chưa xác minh (không tự gán 0đ).",
        ],
    },
    "b3dd2a06-982c-4c8b-9994-cce9c6ee325e": {
        "name": "Bến phà Tuần Châu",
        "city": "Hạ Long",
        "checked_date": "2026-12-02",
        "primary_source_name": "Cổng TTĐT tỉnh Quảng Ninh & Báo Quảng Ninh",
        "primary_source_url": "https://quangninh.gov.vn",
        "osm_source_url": "https://www.openstreetmap.org/node/3559335899",
        "address": "Đường Ngọc Châu, Khu cảng Tuần Châu, Phường Tuần Châu, TP. Hạ Long, Quảng Ninh",
        "opening_hours": "Tuyến phà Tuần Châu – Gia Luận (Cát Bà): Mùa thấp điểm (01/10–15/04) xuất bến Tuần Châu 07:30, 11:30, 15:00 (chiều Gia Luận về 09:00, 13:00, 16:00); Mùa cao điểm (16/04–30/09) xuất bến 07:30, 09:00, 11:30, 13:00, 15:00",
        "ticket_price": None,
        "missing_or_unverified": [
            "Biểu giá vé qua phà theo hành khách & phương tiện: Chưa xác minh trực tuyến (bán trực tiếp tại quầy bến phà, giữ trạng thái thiếu).",
        ],
    },
    "c9b10862-6f4a-5d91-9e52-674066843001": {
        "name": "Cung Quy hoạch, Hội chợ, Triển lãm và Văn hóa tỉnh Quảng Ninh",
        "city": "Hạ Long",
        "checked_date": "2026-12-02",
        "primary_source_name": "Cổng TTĐT tỉnh Quảng Ninh & Cục Du lịch Quốc gia Việt Nam",
        "primary_source_url": "https://quangninh.gov.vn",
        "osm_source_url": "https://www.openstreetmap.org/way/674066843",
        "address": "Đường Trần Quốc Nghiễn, Phường Hồng Hải, TP. Hạ Long, Quảng Ninh",
        "opening_hours": None,
        "ticket_price": None,
        "missing_or_unverified": [
            "Giờ mở cửa khu trưng bày trong nhà: Chưa xác minh (hoạt động theo lịch hội chợ/sự kiện từng đợt của tỉnh).",
            "Giá vé vào cửa khu triển lãm: Chưa xác minh (không tự gán 0đ).",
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
        "checked_date": "2026-11-30",
        "primary_source_name": "Chuyên trang Du lịch Đà Nẵng — Visit Da Nang",
        "primary_source_url": "https://visitdanang.travel/vi/banh-xeo-ba-duong",
        "osm_source_url": "https://www.openstreetmap.org/node/4541527689",
        "address": "23 Kiệt 280 Hoàng Diệu, Phường Bình Hiên, Quận Hải Châu, TP. Đà Nẵng",
        "opening_hours": (
            "Chưa thống nhất giờ đóng cửa giữa hai nguồn (kiểm tra ngày 30/11/2026): "
            "Visit Da Nang ghi 09:30–21:00 (đóng cửa 21:00); "
            "OpenStreetMap ghi Mo-Su 09:30-21:30 (đóng cửa 21:30)."
        ),
        "opening_hours_sources": [
            {
                "source_name": "Chuyên trang Du lịch Đà Nẵng — Visit Da Nang",
                "source_url": "https://visitdanang.travel/vi/banh-xeo-ba-duong",
                "recorded_hours": "09:30 - 21:00",
                "closing_time": "21:00",
                "checked_date": "2026-11-30",
            },
            {
                "source_name": "OpenStreetMap (node/4541527689, khảo sát thực địa 30/10/2026)",
                "source_url": "https://www.openstreetmap.org/node/4541527689",
                "recorded_hours": "Mo-Su 09:30-21:30",
                "closing_time": "21:30",
                "checked_date": "2026-11-30",
            },
        ],
        "opening_hours_conflict_reason": (
            "Hai nguồn ghi nhận hai mốc giờ đóng cửa lệch nhau 30 phút (21:00 theo Visit Da Nang và 21:30 theo OpenStreetMap), "
            "đồng thời thực tế quán đông khách có thể hết bánh hoặc ngưng nhận khách sớm trước giờ đóng cửa; "
            "vì vậy trong khoảng 21:00–21:30 chưa thể khẳng định chắc chắn quán còn phục vụ mà cần liên hệ xác nhận trước khi đến."
        ),
        "ticket_price": None,
        "missing_or_unverified": [
            "Giờ đóng cửa buổi tối (21:00 hay 21:30): Hai nguồn ghi lệch nhau — Visit Da Nang (https://visitdanang.travel/vi/banh-xeo-ba-duong, kiểm tra 30/11/2026) ghi 09:30–21:00, còn OpenStreetMap (https://www.openstreetmap.org/node/4541527689, kiểm tra 30/11/2026) ghi Mo-Su 09:30-21:30; chưa thể khẳng định sau 21:00 còn phục vụ nếu chưa xác nhận trực tiếp.",
            "Khoảng giá món ăn năm 2026: Chưa xác minh (quán chưa công bố bảng giá trực tuyến chính thức năm 2026).",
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

_PRICE_ONLY_QUERY_RE = re.compile(
    r"(giá\s*vé|gia\s*ve|vé\s+vào|chi\s*phí|bao\s+nhiêu\s+tiền|vé\s+bao\s+nhiêu|giá\s+bao\s+nhiêu)",
    re.IGNORECASE,
)

_HOURS_AVAILABILITY_QUERY_RE = re.compile(
    r"(giờ\s*mở\s*cửa|gio\s*mo\s*cua|giờ\s*đóng\s*cửa|gio\s*dong\s*cua|đóng\s*cửa|mở\s*cửa|mấy\s+giờ|"
    r"còn\s+(?:ăn|mở|bán|phục\s*vụ|nhận\s*khách)|ăn\s+được\s+không|ghé\s+(?:ăn|kịp)|"
    r"\b(?:[01]?\d|2[0-3])[:h][0-5]\d\b)",
    re.IGNORECASE,
)

_PRICE_HOURS_SOURCE_QUERY_RE = re.compile(
    r"(giá\s*vé|gia\s*ve|vé\s+vào|chi\s*phí|bao\s+nhiêu\s+tiền|vé\s+bao\s+nhiêu|giá\s+bao\s+nhiêu|"
    r"giờ\s*mở\s*cửa|gio\s*mo\s*cua|giờ\s*đóng\s*cửa|đóng\s*cửa|còn\s+(?:ăn|mở|bán|phục\s*vụ)|ăn\s+được\s+không|"
    r"mấy\s+giờ|nguồn\s+nào|theo\s+nguồn|\b(?:[01]?\d|2[0-3])[:h][0-5]\d\b)",
    re.IGNORECASE,
)

_ALTERNATIVE_PLACES_QUERY_RE = re.compile(
    r"(thay\s+thế|(?:quán|nhà\s+hàng|địa\s+điểm|chỗ|nơi|điểm\s+tham\s+quan|bảo\s+tàng|lựa\s+chọn|phương\s+án)\s+khác|"
    r"gần\s+(?:đó|đây)|xung\s+quanh|lân\s+cận|ngoài\s+ra\s+còn|(?:gợi\s+ý|tìm)\s+thêm\s+(?:quán|nhà\s+hàng|địa\s+điểm|chỗ))",
    re.IGNORECASE,
)


def is_alternative_places_query(message: str) -> bool:
    """Return True only when the user explicitly asks to expand to alternative or nearby places."""
    return bool(_ALTERNATIVE_PLACES_QUERY_RE.search(message or ""))


def resolve_target_place_selection(
    message: str,
    explicit_place_id: Optional[str] = None,
    explicit_place_name: Optional[str] = None,
    session_place: Optional[Dict[str, Optional[str]]] = None,
) -> Optional[Dict[str, Optional[str]]]:
    """Resolve the active POI for this turn.

    CRITICAL ISOLATION RULE:
    - Whenever `explicit_place_id` or `explicit_place_name` is supplied on the request,
      it AUTHORITATIVELY overrides `session_place` (even if the new POI is NOT in Lô 16!),
      preventing any stale museum/previous-POI context from bleeding across a place switch.
    - When neither explicit field is supplied, a POI name mentioned in `message` updates the context;
      otherwise `session_place` is retained for implicit follow-up turns ("nơi này", "giá vé...").
    """
    exp_id = (explicit_place_id or "").strip() or None
    exp_name = (explicit_place_name or "").strip() or None

    # 1. Explicit place_id or place_name from UI ALWAYS wins over prior session_place
    if exp_id or exp_name:
        if exp_id and exp_id in CURATED_LO1_POI_PROVENANCE:
            return {
                "place_id": exp_id,
                "place_name": CURATED_LO1_POI_PROVENANCE[exp_id]["name"],
            }
        if exp_name:
            folded_exp = _fold_vi(exp_name)
            for folded_lo1, lo1_pid in _FOLDED_NAME_TO_LO1_ID:
                if folded_lo1 and folded_lo1 == folded_exp:
                    return {
                        "place_id": lo1_pid,
                        "place_name": CURATED_LO1_POI_PROVENANCE[lo1_pid]["name"],
                    }
        # Non-Lô-16 POI explicitly selected by user -> return it directly, NEVER fall back to session_place!
        return {
            "place_id": exp_id,
            "place_name": exp_name,
        }

    # 2. Check if message text explicitly mentions a curated Lô 16 POI
    folded_msg = _fold_vi(message)
    for folded_name, pid in _FOLDED_NAME_TO_LO1_ID:
        if folded_name and folded_name in folded_msg:
            return {
                "place_id": pid,
                "place_name": CURATED_LO1_POI_PROVENANCE[pid]["name"],
            }

    # 3. Implicit follow-up within the same session
    if session_place and (session_place.get("place_id") or session_place.get("place_name")):
        return dict(session_place)

    return None


def match_curated_lo1_place_id(
    message: str,
    explicit_place_id: Optional[str] = None,
    explicit_place_name: Optional[str] = None,
    session_place_id: Optional[str] = None,
) -> Optional[str]:
    """Backward-compatible helper returning curated Lô 16 place_id only when target is in Lô 16."""
    sel = resolve_target_place_selection(
        message,
        explicit_place_id=explicit_place_id,
        explicit_place_name=explicit_place_name,
        session_place={"place_id": session_place_id, "place_name": None}
        if session_place_id
        else None,
    )
    if sel and sel.get("place_id") in CURATED_LO1_POI_PROVENANCE:
        return sel["place_id"]
    return None


async def fetch_trusted_review_stats(place_id: str) -> Tuple[int, List[Dict[str, Any]]]:
    """Query PostgreSQL for real trusted reviews of `place_id`."""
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


async def fetch_generic_place_record(
    place_id: Optional[str],
    place_name: Optional[str],
) -> Optional[Dict[str, Any]]:
    """Fetch verified OSM/DB metadata for a non-Lô-16 POI from PostgreSQL."""
    try:
        conn = await asyncpg.connect(settings.DATABASE_URL, timeout=3.0)
        try:
            row = None
            if place_id:
                row = await conn.fetchrow(
                    """
                    SELECT p.id::text AS id, p.name, p.address, p.opening_hours,
                           to_char(p.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS updated_date,
                           d.name AS destination_name,
                           ps.source_id AS osm_source_id
                    FROM places p
                    LEFT JOIN destinations d ON d.id = p.destination_id
                    LEFT JOIN place_sources ps ON ps.place_id = p.id AND ps.source_name = 'osm'
                    WHERE p.id = $1::uuid AND p.deleted_at IS NULL
                    LIMIT 1
                    """,
                    place_id,
                )
            elif place_name:
                row = await conn.fetchrow(
                    """
                    SELECT p.id::text AS id, p.name, p.address, p.opening_hours,
                           to_char(p.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS updated_date,
                           d.name AS destination_name,
                           ps.source_id AS osm_source_id
                    FROM places p
                    LEFT JOIN destinations d ON d.id = p.destination_id
                    LEFT JOIN place_sources ps ON ps.place_id = p.id AND ps.source_name = 'osm'
                    WHERE lower(p.name) = lower($1) AND p.deleted_at IS NULL
                    LIMIT 1
                    """,
                    place_name.strip(),
                )
            if not row:
                return None
            return dict(row)
        finally:
            await conn.close()
    except Exception:
        return None


async def build_lo1_place_grounding(
    place_id: str,
    switched_from_place_name: Optional[str] = None,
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

    lines: List[str] = []
    if switched_from_place_name and switched_from_place_name != seed["name"]:
        lines.append(
            f"[CHUYỂN NGỮ CẢNH ĐỊA ĐIỂM: Người dùng đã chuyển từ '{switched_from_place_name}' sang địa điểm mới "
            f"'{seed['name']}' (place_id={place_id}). Mọi từ như 'nơi này', 'ở đây', 'địa điểm này' CHỈ áp dụng cho "
            f"'{seed['name']}'. TUYỆT ĐỐI KHÔNG dùng giá vé, giờ mở cửa hay nguồn của '{switched_from_place_name}'!]"
        )

    lines.extend(
        [
            f"--- [Hồ sơ dữ kiện đã kiểm chứng của địa điểm: {seed['name']} ({seed['city']})] ---",
            f"- Nguồn chính thức: {seed['primary_source_name']} ({seed['primary_source_url']})",
            f"- Nguồn bản đồ đối chiếu: OpenStreetMap ({seed['osm_source_url']})",
            f"- Ngày kiểm tra dữ liệu: {checked_vi} ({seed['checked_date']})",
        ]
    )
    if seed["address"]:
        lines.append(f"- Địa chỉ (đã xác minh): {seed['address']}")
    else:
        lines.append("- Địa chỉ: Chưa xác minh trong dữ liệu hiện có.")

    hours_sources = seed.get("opening_hours_sources") or []
    conflict_reason = seed.get("opening_hours_conflict_reason")

    if hours_sources:
        lines.append(
            "- Giờ mở cửa / đóng cửa (GHI NHẬN XUNG ĐỘT GIỮA CÁC NGUỒN — BẮT BUỘC NÊU ĐỦ TỪNG NGUỒN, GIỜ, URL VÀ NGÀY KIỂM TRA):"
        )
        for idx, hs in enumerate(hours_sources, 1):
            hs_checked_vi = format_checked_date_vi(hs["checked_date"])
            lines.append(
                f"  * Nguồn {idx}: {hs['source_name']} ({hs['source_url']}) — "
                f"Giờ ghi nhận: {hs['recorded_hours']} (đóng cửa lúc {hs['closing_time']}) — "
                f"Ngày kiểm tra: {hs_checked_vi} ({hs['checked_date']})"
            )
        if conflict_reason:
            lines.append(f"  * Lý do chưa thể khẳng định chắc chắn: {conflict_reason}")
            lines.append(
                "  * QUY TẮC BẮT BUỘC KHI NGƯỜI DÙNG HỎI KHUNG GIỜ TỐI (như 21:00–21:30, ví dụ 21:15 còn ăn được không): "
                "TUYỆT ĐỐI KHÔNG khẳng định chắc chắn 'còn ăn được' hay 'đã đóng cửa'. "
                "Phải nêu rõ cả hai mốc đóng cửa 21:00 và 21:30 kèm tên nguồn, URL và ngày kiểm tra tương ứng, "
                "giải thích rõ vì sao chưa thể khẳng định chắc chắn, và khuyên người dùng gọi xác nhận trước khi đến."
            )
    elif seed["opening_hours"]:
        lines.append(f"- Giờ mở cửa (có bằng chứng): {seed['opening_hours']}")
    else:
        lines.append("- Giờ mở cửa: Chưa có thông tin giờ mở cửa đã xác minh trong dữ liệu hiện có.")

    if seed["ticket_price"]:
        lines.append(f"- Giá vé (có bằng chứng): {seed['ticket_price']}")
    else:
        lines.append(
            f"- Giá vé của {seed['name']}: Hiện CHƯA CÓ thông tin giá vé đã xác minh trong dữ liệu hiện có "
            "(không có nguồn chính thức ghi miễn phí hay thu phí; tuyệt đối KHÔNG tự gán 0đ và KHÔNG lấy giá của địa điểm khác)."
        )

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
    for hs in hours_sources:
        u = hs.get("source_url")
        if u and u not in sources:
            sources.append(u)
    for url in (seed["primary_source_url"], seed["osm_source_url"]):
        if url and url not in sources:
            sources.append(url)

    return {
        "place_id": place_id,
        "place_name": seed["name"],
        "city": seed["city"],
        "address": seed["address"],
        "switched_from_place_name": switched_from_place_name,
        "checked_date": seed["checked_date"],
        "checked_date_vi": checked_vi,
        "primary_source_name": seed["primary_source_name"],
        "primary_source_url": seed["primary_source_url"],
        "osm_source_url": seed["osm_source_url"],
        "review_count": review_count,
        "ticket_price": seed["ticket_price"],
        "opening_hours": seed["opening_hours"],
        "opening_hours_sources": hours_sources,
        "opening_hours_conflict_reason": conflict_reason,
        "missing_items": missing_items,
        "context_block": "\n".join(lines),
        "sources": sources,
    }


async def build_active_place_grounding(
    selection: Dict[str, Optional[str]],
    switched_from_place_name: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Build grounding dossier for EITHER a curated Lô 16 POI OR any generic non-Lô-16 POI."""
    pid = selection.get("place_id")
    pname = selection.get("place_name")

    if pid and pid in CURATED_LO1_POI_PROVENANCE:
        return await build_lo1_place_grounding(
            pid, switched_from_place_name=switched_from_place_name
        )

    db_rec = await fetch_generic_place_record(pid, pname)
    resolved_id = (db_rec or {}).get("id") or pid or ""
    resolved_name = (db_rec or {}).get("name") or pname or "Địa điểm đang chọn"
    city = (db_rec or {}).get("destination_name") or ""
    address = (db_rec or {}).get("address")
    opening_hours = (db_rec or {}).get("opening_hours")
    updated_date = (db_rec or {}).get("updated_date")
    updated_date_vi = format_checked_date_vi(updated_date) if updated_date else None
    osm_sid = (db_rec or {}).get("osm_source_id")
    osm_url = f"https://www.openstreetmap.org/{osm_sid}" if osm_sid else None

    review_count = 0
    sample_reviews: List[Dict[str, Any]] = []
    if resolved_id:
        review_count, sample_reviews = await fetch_trusted_review_stats(resolved_id)

    lines: List[str] = []
    if switched_from_place_name and switched_from_place_name != resolved_name:
        lines.append(
            f"[CHUYỂN NGỮ CẢNH ĐỊA ĐIỂM: Người dùng đã chuyển từ '{switched_from_place_name}' sang địa điểm mới "
            f"'{resolved_name}' (place_id={resolved_id}). Mọi từ như 'nơi này', 'ở đây', 'địa điểm này' CHỈ áp dụng cho "
            f"'{resolved_name}'. TUYỆT ĐỐI KHÔNG dùng giá vé, giờ mở cửa hay nguồn của '{switched_from_place_name}'!]"
        )

    header_loc = f" ({city})" if city else ""
    lines.append(f"--- [Hồ sơ dữ kiện của địa điểm: {resolved_name}{header_loc}] ---")
    if osm_url:
        lines.append(f"- Nguồn bản đồ đối chiếu: OpenStreetMap ({osm_url})")
    if opening_hours:
        lines.append(f"- Giờ mở cửa (theo OpenStreetMap): {opening_hours}")
    else:
        lines.append("- Giờ mở cửa: Chưa có thông tin giờ mở cửa đã xác minh trong dữ liệu hiện có.")

    lines.append(
        f"- Giá vé của {resolved_name}: Hiện CHƯA CÓ thông tin giá vé đã xác minh trong dữ liệu hiện có "
        "(không tự gán 0đ và không suy đoán từ nguồn ngoài)."
    )
    if review_count == 0:
        lines.append(
            "- Đánh giá của khách trong dữ liệu: 0 đánh giá — Hiện chưa có đánh giá của khách trong dữ liệu."
        )
    else:
        snippets = "; ".join(f"({r['rating']}/5) {r['content']}" for r in sample_reviews)
        lines.append(f"- Đánh giá xác thực của khách ({review_count} đánh giá): {snippets}")

    missing_items = [
        "Giá vé tham quan / dịch vụ: Chưa có thông tin giá đã xác minh trong dữ liệu hiện có."
    ]
    if not opening_hours:
        missing_items.append("Giờ mở cửa: Chưa có thông tin đã xác minh trong dữ liệu hiện có.")

    return {
        "place_id": resolved_id,
        "place_name": resolved_name,
        "city": city or None,
        "address": address,
        "switched_from_place_name": switched_from_place_name,
        "checked_date": updated_date,
        "checked_date_vi": updated_date_vi,
        "primary_source_name": "OpenStreetMap" if osm_url else None,
        "primary_source_url": osm_url,
        "osm_source_url": osm_url,
        "review_count": review_count,
        "ticket_price": None,
        "opening_hours": opening_hours,
        "missing_items": missing_items,
        "context_block": "\n".join(lines),
        "sources": [osm_url] if osm_url else [],
    }


def build_verified_poi_fallback_reply(
    message: str,
    dossier: Dict[str, Any],
    error_code: str = "PROVIDER_OVERLOADED",
) -> str:
    """Build a strictly provenance-bounded fallback reply from verified DB/dossier data ONLY.

    Never invents itineraries, recommendations, prices, hours, or external facts.
    """
    place_name = dossier.get("place_name") or "Địa điểm đã chọn"
    city = dossier.get("city")
    loc_suffix = f" ({city})" if city else ""
    date_label = dossier.get("checked_date_vi") or dossier.get("checked_date") or "gần nhất trong kho dữ liệu"

    reason_map = {
        "PROVIDER_RATE_LIMITED": "Mô hình hội thoại AI đang chạm giới hạn lượt gọi tạm thời",
        "PROVIDER_TIMEOUT": "Mô hình hội thoại AI phản hồi quá thời gian chờ",
        "PROVIDER_OVERLOADED": "Mô hình hội thoại AI đang có lượng truy cập cao tạm thời",
    }
    reason_prefix = reason_map.get(
        error_code,
        "Mô hình hội thoại AI đang tạm gián đoạn kết nối",
    )

    header = (
        f"{reason_prefix}; dưới đây là **thông tin đã xác minh trong kho dữ liệu GoMate** cho "
        f"**{place_name}**{loc_suffix} *(ngày kiểm tra/cập nhật dữ liệu: **{date_label}**)*:"
    )

    msg = message or ""
    hours_sources = dossier.get("opening_hours_sources") or []
    is_hours_q = bool(_HOURS_AVAILABILITY_QUERY_RE.search(msg))
    is_price_only_q = bool(_PRICE_ONLY_QUERY_RE.search(msg))
    is_review_q = bool(_REVIEW_QUERY_RE.search(msg)) and not bool(
        _PRICE_HOURS_SOURCE_QUERY_RE.search(msg)
    )

    if is_review_q and dossier.get("review_count", 0) == 0:
        return (
            f"{header}\n\n"
            f"* **Đánh giá của khách:** Hiện **chưa có đánh giá của khách trong dữ liệu** hệ thống "
            f"(0 đánh giá xác thực tính đến ngày {date_label}). Hệ thống không tự tổng hợp hay suy đoán nhận xét từ nguồn ngoài."
        )

    if is_price_only_q and dossier.get("ticket_price") is None:
        src_clause = (
            f"\n* **Nguồn đối chiếu:** {dossier.get('primary_source_name') or 'OpenStreetMap'} ({dossier['primary_source_url']})."
            if dossier.get("primary_source_url")
            else ""
        )
        return (
            f"{header}\n\n"
            f"* **Giá vé / chi phí:** Hiện **chưa có thông tin giá vé đã xác minh trong dữ liệu hiện có** "
            f"(giữ trạng thái **chưa xác minh**, không tự gán 0đ).{src_clause}"
        )

    if len(hours_sources) >= 2 and is_hours_q:
        src_bullets = "\n".join(
            f"* **{hs['source_name']}** ({hs['source_url']}): ghi giờ hoạt động **{hs['recorded_hours']}** "
            f"(đóng cửa lúc **{hs['closing_time']}**, ngày kiểm tra **{format_checked_date_vi(hs['checked_date'])}**)."
            for hs in hours_sources
        )
        reason_text = dossier.get("opening_hours_conflict_reason") or (
            "Hai nguồn ghi nhận giờ đóng cửa khác nhau (21:00 và 21:30), đồng thời quán có thể hết món sớm khi đông khách."
        )
        m_time = re.search(r"\b(?:[01]?\d|2[0-3])[:h][0-5]\d\b", msg)
        target_clause = (
            f"lúc **{m_time.group(0)}** quán còn phục vụ hay không"
            if m_time
            else "giờ đóng cửa chính xác buổi tối của quán"
        )
        return (
            f"{header}\n\n"
            f"Đối với **{place_name}**, hiện **chưa thể khẳng định chắc chắn** {target_clause} "
            f"vì hai nguồn dữ liệu đã kiểm chứng đang ghi nhận **hai mốc giờ đóng cửa khác nhau (`21:00` và `21:30`)**:\n\n"
            f"{src_bullets}\n\n"
            f"**Lưu ý:** {reason_text} Bạn nên gọi điện xác nhận trực tiếp trước khi di chuyển."
        )

    bullets: List[str] = []
    if dossier.get("address"):
        bullets.append(f"* **Địa chỉ:** {dossier['address']}")
    else:
        bullets.append("* **Địa chỉ chi tiết:** Chưa xác minh đầy đủ trong dữ liệu hiện có.")

    if len(hours_sources) >= 2:
        hs_summary = "; ".join(
            f"{hs['source_name']} ({hs['source_url']}): **{hs['recorded_hours']}** (kiểm tra {format_checked_date_vi(hs['checked_date'])})"
            for hs in hours_sources
        )
        bullets.append(f"* **Giờ hoạt động (ghi nhận lệch giữa 2 nguồn):** {hs_summary}")
    elif dossier.get("opening_hours"):
        bullets.append(f"* **Giờ mở cửa:** {dossier['opening_hours']}")
    else:
        bullets.append("* **Giờ mở cửa:** Chưa xác minh trong dữ liệu hiện có.")

    if dossier.get("ticket_price"):
        bullets.append(f"* **Giá vé / chi phí đã xác minh:** {dossier['ticket_price']}")
    else:
        bullets.append("* **Giá vé / chi phí:** Chưa có thông tin giá đã xác minh (không tự suy đoán).")

    rev_count = int(dossier.get("review_count") or 0)
    if rev_count > 0:
        bullets.append(f"* **Đánh giá xác thực trong hệ thống:** {rev_count} đánh giá.")
    else:
        bullets.append("* **Đánh giá của khách trong hệ thống:** 0 đánh giá xác thực.")

    if dossier.get("primary_source_url"):
        bullets.append(
            f"* **Nguồn đối chiếu:** {dossier.get('primary_source_name') or 'OpenStreetMap'} "
            f"({dossier['primary_source_url']}) — ngày kiểm tra/cập nhật: **{date_label}**."
        )

    bullets.append(
        "\n*(Để lập lịch trình chi tiết hoặc hỏi mở rộng ngoài hồ sơ đã xác minh, bạn có thể bấm **Thử lại** sau ít giây khi mô hình hội thoại khôi phục.)*"
    )
    return f"{header}\n\n" + "\n".join(bullets)


def enforce_poi_grounding_guardrails(
    message: str,
    reply: str,
    dossier: Optional[Dict[str, Any]],
) -> str:
    """Guarantee strict truthfulness on zero-review questions, unverified-price questions, and place switches."""
    if not reply or not dossier:
        return reply

    msg = message or ""
    is_review_q = bool(_REVIEW_QUERY_RE.search(msg))
    is_price_only_q = bool(_PRICE_ONLY_QUERY_RE.search(msg))
    is_price_hours_q = bool(_PRICE_HOURS_SOURCE_QUERY_RE.search(msg))
    switched_prev = dossier.get("switched_from_place_name")

    out = reply.strip()

    # Guard against stale previous-POI leakage on place switch
    leaked_prev_poi = bool(
        switched_prev
        and switched_prev.lower() != dossier["place_name"].lower()
        and switched_prev.lower() in out.lower()
    )

    # Case 1: Customer review question when review_count == 0
    if is_review_q and dossier["review_count"] == 0 and not is_price_hours_q:
        has_honest_no_review = bool(
            re.search(
                r"(chưa\s+có\s+đánh\s+giá|0\s+đánh\s+giá|chưa\s+ghi\s+nhận\s+đánh\s+giá)",
                out,
                re.IGNORECASE,
            )
        )
        if not has_honest_no_review or leaked_prev_poi:
            date_clause = (
                f" tính đến ngày kiểm tra {dossier['checked_date_vi']}"
                if dossier.get("checked_date_vi")
                else ""
            )
            out = (
                f"Đối với **{dossier['place_name']}**, hiện **chưa có đánh giá của khách trong dữ liệu** hệ thống "
                f"(0 đánh giá xác thực{date_clause}). "
                "Vì vậy Wandy không tổng hợp hay suy đoán nhận xét của khách từ nguồn bên ngoài."
            )
        return out

    # Case 2A: Price question when POI has NO verified ticket_price (e.g. Tháp Đồng Hồ or generic OSM POI)
    if is_price_only_q and dossier.get("ticket_price") is None:
        has_unverified_price_statement = bool(
            re.search(
                r"(chưa\s+có\s+(?:thông\s+tin\s+)?giá|chưa\s+xác\s+minh|chưa\s+rõ\s+giá|không\s+có\s+thông\s+tin\s+giá)",
                out,
                re.IGNORECASE,
            )
        )
        falsely_claims_price = bool(
            re.search(r"\b\d{1,3}(?:[.,]\d{3})+\s*(?:đ|đồng|vnd|vnđ)\b", out, re.IGNORECASE)
        )
        if not has_unverified_price_statement or falsely_claims_price or leaked_prev_poi:
            src_note = ""
            if dossier.get("primary_source_url"):
                date_part = (
                    f", ngày kiểm tra **{dossier['checked_date_vi']}**"
                    if dossier.get("checked_date_vi")
                    else ""
                )
                src_note = (
                    f" Nguồn đối chiếu hiện có là **{dossier.get('primary_source_name') or 'OpenStreetMap'}** "
                    f"({dossier['primary_source_url']}{date_part})."
                )
            return (
                f"Đối với **{dossier['place_name']}**, hiện **chưa có thông tin giá vé đã xác minh trong dữ liệu hiện có** "
                f"(chưa có nguồn chính thức xác nhận miễn phí hay mức thu phí cụ thể, nên hệ thống giữ trạng thái **chưa xác minh** và không tự gán 0đ).{src_note}"
            )

    # Case 2B: Multi-source conflicted closing hours (e.g. Bánh Xèo Bà Dưỡng 21:00 vs 21:30)
    hours_sources = dossier.get("opening_hours_sources") or []
    is_hours_q = bool(_HOURS_AVAILABILITY_QUERY_RE.search(msg))
    if len(hours_sources) >= 2 and is_hours_q:
        has_all_closing_times = all(hs["closing_time"] in out for hs in hours_sources)
        has_all_urls = all(hs["source_url"].lower() in out.lower() for hs in hours_sources)
        checked_vi = dossier.get("checked_date_vi") or ""
        checked_iso = dossier.get("checked_date") or ""
        has_checked_date = (checked_vi and checked_vi in out) or (checked_iso and checked_iso in out)
        has_uncertainty = bool(
            re.search(
                r"(chưa\s+thể\s+khẳng\s+định|chưa\s+chắc\s+chắn|không\s+thể\s+khẳng\s+định|lệch\s+nhau|mâu\s+thuẫn|khác\s+nhau)",
                out,
                re.IGNORECASE,
            )
        )
        unqualified_yes = bool(
            re.search(
                r"(có,\s*bạn\s+vẫn\s+có\s+thể|bạn\s+vẫn\s+có\s+thể\s+(?:ghé\s+)?ăn\s+được)",
                out,
                re.IGNORECASE,
            )
        ) and not has_uncertainty

        if unqualified_yes or not has_all_closing_times or not has_uncertainty or leaked_prev_poi:
            src_bullets = "\n".join(
                f"* **{hs['source_name']}** ({hs['source_url']}): ghi giờ hoạt động **{hs['recorded_hours']}** "
                f"(đóng cửa lúc **{hs['closing_time']}**, ngày kiểm tra **{format_checked_date_vi(hs['checked_date'])}**)."
                for hs in hours_sources
            )
            reason_text = dossier.get("opening_hours_conflict_reason") or (
                "Hai nguồn ghi nhận giờ đóng cửa khác nhau (21:00 và 21:30), đồng thời quán có thể hết bánh sớm khi đông khách."
            )
            m_time = re.search(r"\b(?:[01]?\d|2[0-3])[:h][0-5]\d\b", msg)
            target_clause = (
                f"lúc **{m_time.group(0)}** quán còn phục vụ hay không"
                if m_time
                else "giờ đóng cửa chính xác buổi tối của quán"
            )
            return (
                f"Đối với **{dossier['place_name']}**, hiện **chưa thể khẳng định chắc chắn** {target_clause} "
                f"vì hai nguồn dữ liệu đã kiểm chứng đang ghi nhận **hai mốc giờ đóng cửa khác nhau (`21:00` và `21:30`)**:\n\n"
                f"{src_bullets}\n\n"
                f"**Lý do chưa thể khẳng định & khuyến nghị:** {reason_text} "
                f"Bạn nên gọi điện xác nhận trực tiếp với quán trước khi di chuyển."
            )

        if not has_all_urls or not has_checked_date:
            src_lines = [
                f"* **Nguồn đối chiếu {idx}:** {hs['source_name']} ({hs['source_url']}) — "
                f"Giờ ghi nhận: **{hs['recorded_hours']}** (đóng cửa **{hs['closing_time']}**) — "
                f"Ngày kiểm tra: **{format_checked_date_vi(hs['checked_date'])}**."
                for idx, hs in enumerate(hours_sources, 1)
            ]
            out = out + "\n\n" + "\n".join(src_lines)
        return out

    # Case 2C: Price / opening hours / source question -> ensure source, checked date, and missing items are present
    if is_price_hours_q:
        lower = out.lower()
        checked_vi = dossier.get("checked_date_vi")
        checked_iso = dossier.get("checked_date")
        src_url = dossier.get("primary_source_url")

        append_notes: List[str] = []
        if src_url and checked_vi and checked_iso:
            if checked_vi not in out and checked_iso not in out:
                append_notes.append(
                    f"* **Nguồn & ngày kiểm tra:** {dossier['primary_source_name']} ({src_url}) — Ngày kiểm tra: **{checked_vi}**."
                )
            elif src_url.lower() not in lower and (dossier["primary_source_name"] or "").lower() not in lower:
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


_MULTI_ASPECT_HOURS_RE = re.compile(
    r"(giờ\s*mở\s*cửa|gio\s*mo\s*cua|giờ\s*đóng\s*cửa|gio\s*dong\s*cua|giờ\s*hoạt\s*động|gio\s*hoat\s*dong|"
    r"khung\s*giờ|mở\s*cửa|mo\s*cua|đóng\s*cửa|dong\s*cua|mấy\s*giờ|may\s*gio|\b(?:[01]?\d|2[0-3])[:h][0-5]\d\b)",
    re.IGNORECASE,
)

_MULTI_ASPECT_PRICE_RE = re.compile(
    r"(bảng\s*giá|bang\s*gia|giá\s*vé|gia\s*ve|giá\s*cả|gia\s*ca|mức\s*giá|muc\s*gia|thực\s*đơn|thuc\s*don|"
    r"\bmenu\b|chi\s*phí|chi\s*phi|bao\s*nhiêu\s*tiền|bao\s*nhieu\s*tien|vé\s*vào|vé\s*tham\s*quan|giá\s*bao\s*nhiêu)",
    re.IGNORECASE,
)

_MULTI_ASPECT_REVIEW_RE = re.compile(
    r"(đánh\s*giá|danh\s*gia|nhận\s*xét|nhan\s*xet|\breview\b)",
    re.IGNORECASE,
)

_MULTI_ASPECT_ADDRESS_RE = re.compile(
    r"(địa\s*chỉ|dia\s*chi|ở\s*đâu|o\s*dau|số\s*mấy|đường\s*nào)",
    re.IGNORECASE,
)


def detect_poi_non_media_aspects(message: str) -> Dict[str, bool]:
    """Identify whether a POI question asks for operational/factual fields alongside photos/videos."""
    msg = message or ""
    return {
        "hours": bool(_MULTI_ASPECT_HOURS_RE.search(msg)),
        "price": bool(_MULTI_ASPECT_PRICE_RE.search(msg)),
        "reviews": bool(_MULTI_ASPECT_REVIEW_RE.search(msg)),
        "address": bool(_MULTI_ASPECT_ADDRESS_RE.search(msg)),
    }


def format_multi_aspect_poi_media_reply(
    message: str,
    dossier: Dict[str, Any],
    photo_result: Optional[Dict[str, Any]] = None,
    video_reply_text: Optional[str] = None,
) -> str:
    """Build a complete, truthful multi-aspect reply when photos/videos are requested together with hours/price/reviews/address."""
    aspects = detect_poi_non_media_aspects(message)
    place_name = (dossier.get("place_name") or (photo_result or {}).get("place_name") or "địa điểm này").strip()
    city = dossier.get("city")
    loc_label = f" ({city})" if city else ""
    checked_label = dossier.get("checked_date_vi") or dossier.get("checked_date")
    src_name = dossier.get("primary_source_name") or ("OpenStreetMap" if dossier.get("primary_source_url") else None)
    src_url = dossier.get("primary_source_url")

    sections: List[str] = [
        f"Dưới đây là thông tin đối chiếu từ kho dữ liệu GoMate cho **{place_name}**{loc_label}:"
    ]

    # 1. Photos aspect
    if photo_result is not None:
        photos = list(photo_result.get("photos") or [])
        if photo_result.get("photo_status") == "ok" and photos:
            sections.append(
                f"1. **Hình ảnh thực tế:** Có **{len(photos[:3])} ảnh đã xác minh** từ dữ liệu nguồn của **{place_name}** "
                "(hiển thị kèm chú thích, tác giả và nguồn gốc bên dưới)."
            )
        else:
            sections.append(
                f"1. **Hình ảnh thực tế:** Hiện **đang thiếu ảnh đã xác minh** — GoMate chưa có ảnh đã xác minh cho **{place_name}** trong dữ liệu hiện có."
            )

    next_idx = 2 if photo_result is not None else 1

    if video_reply_text:
        sections.append(f"{next_idx}. **Video trải nghiệm:** {video_reply_text}")
        next_idx += 1

    # 2. Opening hours aspect
    if aspects["hours"]:
        hours_sources = dossier.get("opening_hours_sources") or []
        if len(hours_sources) >= 2:
            hs_text = "; ".join(
                f"**{hs['source_name']}** ({hs['source_url']}): **{hs['recorded_hours']}** (đóng cửa **{hs['closing_time']}**, kiểm tra {format_checked_date_vi(hs['checked_date'])})"
                for hs in hours_sources
            )
            sections.append(
                f"{next_idx}. **Giờ mở cửa:** Ghi nhận hai nguồn có mốc đóng cửa lệch nhau — {hs_text}. Bạn nên liên hệ xác nhận trước khi ghé muộn."
            )
        elif dossier.get("opening_hours"):
            prov_note = f" *(theo {src_name}: {src_url})*" if src_name and src_url else ""
            sections.append(
                f"{next_idx}. **Giờ mở cửa:** **{dossier['opening_hours']}**{prov_note}."
            )
        else:
            sections.append(
                f"{next_idx}. **Giờ mở cửa:** Hiện **đang thiếu thông tin giờ mở cửa đã xác minh** trong dữ liệu hiện có."
            )
        next_idx += 1

    # 3. Price / menu aspect
    if aspects["price"]:
        if dossier.get("ticket_price"):
            date_note = f", kiểm tra ngày {checked_label}" if checked_label else ""
            prov_note = f" *(nguồn: {src_name} — {src_url}{date_note})*" if src_name and src_url else ""
            sections.append(
                f"{next_idx}. **Bảng giá / Giá vé:** **{dossier['ticket_price']}**{prov_note}."
            )
        else:
            sections.append(
                f"{next_idx}. **Bảng giá / Chi phí:** Hiện **đang thiếu thông tin bảng giá hoặc giá vé đã xác minh** trong dữ liệu hiện có "
                "(hệ thống giữ trạng thái **chưa xác minh**, không tự suy đoán hay tự gán 0đ)."
            )
        next_idx += 1

    # 4. Reviews aspect (only if requested)
    if aspects["reviews"]:
        rev_count = int(dossier.get("review_count") or 0)
        if rev_count > 0:
            sections.append(
                f"{next_idx}. **Đánh giá của khách:** Ghi nhận **{rev_count} đánh giá xác thực** trong hệ thống."
            )
        else:
            sections.append(
                f"{next_idx}. **Đánh giá của khách:** Hiện **đang thiếu đánh giá của khách** trong dữ liệu hệ thống (0 đánh giá xác thực)."
            )
        next_idx += 1

    # 5. Address / provenance footer
    if aspects["address"]:
        if dossier.get("address"):
            sections.append(f"{next_idx}. **Địa chỉ:** **{dossier['address']}**.")
        else:
            sections.append(
                f"{next_idx}. **Địa chỉ chi tiết:** Hiện **đang thiếu địa chỉ chi tiết đã xác minh** trong dữ liệu hiện có."
            )
    elif dossier.get("address"):
        src_tail = f" · Nguồn đối chiếu: {src_name} ({src_url})" if src_name and src_url else ""
        sections.append(f"* **Địa chỉ đã ghi nhận:** {dossier['address']}{src_tail}.")

    return "\n\n".join(sections)
