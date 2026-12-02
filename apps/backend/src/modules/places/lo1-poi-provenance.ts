/**
 * Governed Lô 1 (16 POIs) operational & pricing provenance manifest (checked 2026-11-27).
 *
 * Strictly exposes evidence-backed fields with official source URL + checked date,
 * and explicitly enumerates missing or unverified fields so the UI never fabricates
 * prices, opening hours, or visitor reviews.
 */

export interface MissingOrUnverifiedFieldItem {
  field: string;
  label: string;
  status: 'chưa có dữ liệu' | 'chưa xác minh' | 'còn thiếu' | 'nguồn tạm lỗi';
  reason: string;
}

export interface PlaceOperationalProvenance {
  checkedDate: string;
  checkedDateDisplay: string;
  primarySourceName: string;
  primarySourceUrl: string;
  corroboratingUrls: string[];
  address: string | null;
  website: string | null;
  ticketPriceStatus: 'verified' | 'route_shared' | 'unverified';
  ticketPriceSummary: string | null;
  ticketTiers: string | null;
  openingHoursStatus: 'verified' | 'partial_conflict' | 'unverified';
  openingHoursSummary: string | null;
  openingHoursNote: string | null;
  missingOrUnverifiedFields: MissingOrUnverifiedFieldItem[];
}

interface CuratedLo1ProvenanceSeed {
  name: string;
  checkedDate: string;
  primarySourceName: string;
  primarySourceUrl: string;
  corroboratingUrls: string[];
  address?: string | null;
  website?: string | null;
  ticketPriceStatus: 'verified' | 'route_shared' | 'unverified';
  ticketPriceSummary: string | null;
  ticketTiers: string | null;
  openingHoursStatus: 'verified' | 'partial_conflict' | 'unverified';
  openingHoursSummary: string | null;
  openingHoursNote: string | null;
  curatedMissingFields: MissingOrUnverifiedFieldItem[];
}

export function formatCheckedDateVi(isoDate: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate.trim());
  if (!m) return isoDate;
  return `${m[3]}/${m[2]}/${m[1]}`;
}

export const CURATED_LO1_POI_PROVENANCE: Record<string, CuratedLo1ProvenanceSeed> = {
  'ade2140c-7945-4044-b99a-b1a028edce9e': {
    name: 'Vịnh Hạ Long',
    checkedDate: '2026-11-27',
    primarySourceName: 'Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long',
    corroboratingUrls: [
      'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
      'https://halongbay.com.vn/p/57-mien-giam-phi-tham-quan-vinh-ha-long',
    ],
    ticketPriceStatus: 'route_shared',
    ticketPriceSummary: 'Áp dụng vé theo tuyến VHL1–VHL8: 70.000đ – 600.000đ/người (ban ngày); 500.000đ – 750.000đ/người (lưu trú đêm)',
    ticketTiers: 'Không bán vé điểm lẻ; trẻ <1,2m hoặc <7 tuổi miễn phí (0đ); trẻ 7–<16 tuổi giảm 20%; công dân VN >=60 tuổi giảm 50% (chưa gồm tiền thuê tàu và phí qua cảng).',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00, điểm tham quan 07:30–17:00; Mùa hè (01/04–31/10): tàu 05:00–20:00, điểm tham quan 07:30–17:30',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'boat_charter_and_port_fee',
        label: 'Giá thuê tàu tham quan & phí hành khách qua cảng',
        status: 'còn thiếu',
        reason: 'Chưa gộp trong vé tuyến VHL1–VHL8; phụ thuộc loại tàu và bến xuất phát.',
      },
    ],
  },
  '8f2b5a69-1293-4efe-8fc5-3a74193edd0f': {
    name: 'Bảo tàng Quảng Ninh',
    checkedDate: '2026-11-27',
    primarySourceName: 'Cổng thông tin Bảo tàng – Thư viện Quảng Ninh',
    primarySourceUrl: 'https://baotangthuvienquangninh.vn/vi',
    corroboratingUrls: [
      'https://baotangthuvienquangninh.vn/vi/post/56',
      'https://www.openstreetmap.org/node/5395107122',
    ],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Người lớn: 40.000đ/lượt · Sinh viên/học viên: 20.000đ/lượt · Học sinh (7–16 tuổi): 10.000đ/lượt · Trẻ <1,2m: 0đ (miễn phí)',
    ticketTiers: 'Vé điểm độc lập theo Nghị quyết 131/2018/NQ-HĐND của HĐND tỉnh Quảng Ninh.',
    openingHoursStatus: 'partial_conflict',
    openingHoursSummary: 'Hàng ngày (ban ngày): Sáng 08:00–12:00, Chiều 13:00–17:00',
    openingHoursNote: 'Mở cửa cả 7 ngày/tuần theo cổng vận hành chính thức năm 2026.',
    curatedMissingFields: [
      {
        field: 'opening_hours_evening_pilot',
        label: 'Khung giờ tối "Bảo tàng đêm" (17:00–22:00 Thứ 6–CN)',
        status: 'chưa xác minh',
        reason: 'Từng công bố thử nghiệm tháng 05/2026 nhưng không còn hiển thị trên trang chủ chính thức khi kiểm tra ngày 27/11/2026.',
      },
      {
        field: 'audio_guide_fee',
        label: 'Mức phí thuyết minh tự động (Audio Guide)',
        status: 'còn thiếu',
        reason: 'Thu riêng theo QĐ 167/QĐ nhưng chưa có bảng mức giá chi tiết đã xác minh trên nguồn trực tuyến.',
      },
    ],
  },
  '65562a67-84ff-44a0-990d-31917a2a9bd0': {
    name: 'Tháp Đồng Hồ',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cổng TTĐT tỉnh Quảng Ninh & Báo Quảng Ninh',
    primarySourceUrl: 'https://quangninh.gov.vn',
    corroboratingUrls: [
      'https://baoquangninh.vn',
      'https://www.openstreetmap.org/way/674228542',
    ],
    address:
      'Vòng xuyến ngã năm Trần Hưng Đạo – Lê Thánh Tông – 25/4, Phường Bạch Đằng, TP. Hạ Long, Quảng Ninh',
    website: null,
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'unverified',
    openingHoursSummary: null,
    openingHoursNote:
      'Công trình nằm tại đảo giao thông trung tâm Hòn Gai; chưa có văn bản chính thức công bố giờ tham quan hoặc lịch bật đèn LED và đài phun nước nghệ thuật buổi tối.',
    curatedMissingFields: [
      {
        field: 'opening_hours',
        label: 'Giờ mở cửa / lịch bật đèn LED & đài phun nước buổi tối',
        status: 'chưa xác minh',
        reason: 'Chưa có văn bản chính thức công bố khung giờ vận hành chiếu sáng và phun nước cố định hàng ngày.',
      },
      {
        field: 'ticket_price',
        label: 'Giá vé tham quan',
        status: 'chưa xác minh',
        reason: 'Công trình công cộng ngoài trời không có quầy bán vé, nhưng chưa có văn bản quy chế ghi biểu giá 0đ; giữ trống theo quy tắc không tự gán 0đ.',
      },
    ],
  },
  '9a979427-a0bb-421d-b75f-2a6ee79b120b': {
    name: 'Động Thiên Cung',
    checkedDate: '2026-11-27',
    primarySourceName: 'Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
    corroboratingUrls: ['https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long'],
    ticketPriceStatus: 'route_shared',
    ticketPriceSummary: 'Thuộc vé Tuyến VHL1 (250.000đ/người), VHL5 (250.000đ/người) hoặc VHL7 (600.000đ/người)',
    ticketTiers: 'Không bán vé điểm lẻ riêng; dùng chung vé tuyến với Hang Đầu Gỗ (chưa gồm tiền tàu và phí cảng).',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Mùa đông (01/11–15/04): 07:30–17:00; Mùa hè (16/04–31/10): 07:30–17:30',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'boat_and_port_fee',
        label: 'Chi phí thuê tàu ra đảo & phí qua cảng',
        status: 'còn thiếu',
        reason: 'Thu riêng ngoài giá vé tuyến tham quan Vịnh Hạ Long.',
      },
    ],
  },
  '9fbcb0b4-27bc-4482-a8e3-8be6e3c72677': {
    name: 'Hang Đầu Gỗ',
    checkedDate: '2026-11-27',
    primarySourceName: 'Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
    corroboratingUrls: ['https://halongbay.com.vn/p/58-muc-phi-tham-quan-vinh-ha-long'],
    ticketPriceStatus: 'route_shared',
    ticketPriceSummary: 'Thuộc vé Tuyến VHL1 (250.000đ/người), VHL5 (250.000đ/người) hoặc VHL7 (600.000đ/người)',
    ticketTiers: 'Không bán vé điểm lẻ riêng; dùng chung vé tuyến với Động Thiên Cung (chưa gồm tiền tàu và phí cảng).',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Mùa đông (01/11–15/04): 07:30–17:00; Mùa hè (16/04–31/10): 07:30–17:30',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'boat_and_port_fee',
        label: 'Chi phí thuê tàu ra đảo & phí qua cảng',
        status: 'còn thiếu',
        reason: 'Thu riêng ngoài giá vé tuyến tham quan Vịnh Hạ Long.',
      },
    ],
  },
  '1a95430d-289d-4663-91b8-ae64ede4f9a4': {
    name: 'Sunworld',
    checkedDate: '2026-11-27',
    primarySourceName: 'Sun World Ha Long',
    primarySourceUrl: 'https://sunworld.vn/operations',
    corroboratingUrls: ['https://booking.sunworld.vn/catalog?location=Halong&date=2026-11-27'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Cáp treo Nữ Hoàng & Đồi Mặt Trời: Người lớn 380.000đ tại quầy (369.000đ online) · Trẻ em (1m–1,4m) 280.000đ tại quầy (272.000đ online) · Trẻ <1m: 0đ',
    ticketTiers: 'Dragon Park và Typhoon Water Park tạm đóng mùa đông tháng 11/2026.',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Lịch mùa đông (Cáp treo Nữ Hoàng & Đồi Mặt Trời): Thứ 2–Thứ 6 14:00–20:00; Thứ 7–Chủ Nhật 09:00–20:00',
    openingHoursNote: 'Dragon Park & Water Park tạm nghỉ mùa đông theo bảng vận hành ngày 27/11/2026.',
    curatedMissingFields: [],
  },
  '871a6ee7-1d46-49bb-957a-ff50260b1f3b': {
    name: 'Ha Long International Cruise Port',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongport.vn/gioi-thieu/',
    corroboratingUrls: [
      'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
      'https://www.openstreetmap.org/node/7044140886',
    ],
    address: 'Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh',
    website: 'https://halongport.vn/gioi-thieu/',
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'verified',
    openingHoursSummary:
      'Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'passenger_port_fee',
        label: 'Phí hành khách qua cảng & giá thuê tàu',
        status: 'nguồn tạm lỗi',
        reason: 'Thu riêng ngoài vé tuyến VHL1–VHL8; tab biểu phí dịch vụ trên halongport.vn trả mã HTTP 403 khi kiểm tra ngày 02/12/2026.',
      },
    ],
  },
  '13317b2d-7b15-40e5-8a3d-63c80425ae8e': {
    name: 'Cảng tàu khách quốc tế Hạ Long',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongport.vn/gioi-thieu/',
    corroboratingUrls: [
      'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
      'https://www.openstreetmap.org/node/12759133301',
    ],
    address: 'Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh',
    website: 'https://halongport.vn/gioi-thieu/',
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'verified',
    openingHoursSummary:
      'Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'passenger_port_fee',
        label: 'Phí hành khách qua cảng & giá thuê tàu',
        status: 'nguồn tạm lỗi',
        reason: 'Thu riêng ngoài vé tuyến VHL1–VHL8; tab biểu phí dịch vụ trên halongport.vn trả mã HTTP 403 khi kiểm tra ngày 02/12/2026.',
      },
    ],
  },
  '0118b23e-ed95-4fc4-b26a-74b761e3eb6f': {
    name: 'Cảng tàu khách quốc tế Hạ Long',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cảng tàu khách quốc tế Hạ Long & Ban Quản lý Vịnh Hạ Long',
    primarySourceUrl: 'https://halongport.vn/gioi-thieu/',
    corroboratingUrls: [
      'https://halongbay.com.vn/c/thoi-gian-on-khach-tham-quan',
      'https://www.openstreetmap.org/node/14053384506',
    ],
    address: 'Số 9 Đường Hạ Long, Phường Bãi Cháy, TP. Hạ Long, Quảng Ninh',
    website: 'https://halongport.vn/gioi-thieu/',
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'verified',
    openingHoursSummary:
      'Mùa đông (01/11–31/03): tàu xuất bến 05:30–19:00 hàng ngày; Mùa hè (01/04–31/10): 05:00–20:00 (nhà ga đón khách 06:30–19:00)',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'passenger_port_fee',
        label: 'Phí hành khách qua cảng & giá thuê tàu',
        status: 'nguồn tạm lỗi',
        reason: 'Thu riêng ngoài vé tuyến VHL1–VHL8; tab biểu phí dịch vụ trên halongport.vn trả mã HTTP 403 khi kiểm tra ngày 02/12/2026.',
      },
    ],
  },
  '6215446b-2fdd-4014-aacf-23de6e45e264': {
    name: 'Chợ Hạ Long II',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cổng TTĐT tỉnh Quảng Ninh, Báo Quảng Ninh & OpenStreetMap',
    primarySourceUrl: 'https://baoquangninh.vn',
    corroboratingUrls: [
      'https://quangninh.gov.vn',
      'https://www.openstreetmap.org/way/673558390',
    ],
    address:
      'Khu vực ngã tư Loong Toòng (giáp phố Tô Hiến Thành – Lê Lợi), Phường Hồng Gai (trước là P. Yết Kiêu / Trần Hưng Đạo), Quảng Ninh',
    website: null,
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'unverified',
    openingHoursSummary: null,
    openingHoursNote:
      'Tọa độ OSM way/673558390 (20.95826, 107.08499) nằm tại ngã tư Loong Toòng (giáp phố Tô Hiến Thành – Lê Lợi; trước thuộc P. Yết Kiêu sáp nhập P. Trần Hưng Đạo, nay thuộc P. Hồng Gai). Chưa có số nhà niêm yết hay giờ đóng/mở trực tuyến chính thức của Ban quản lý chợ.',
    curatedMissingFields: [
      {
        field: 'opening_hours',
        label: 'Giờ mở cửa chợ',
        status: 'chưa xác minh',
        reason: 'Ban quản lý Chợ Hạ Long II chưa công bố giờ đóng/mở chính thức trực tuyến; giữ trạng thái thiếu.',
      },
      {
        field: 'ticket_price',
        label: 'Giá vé / phí gửi xe',
        status: 'chưa xác minh',
        reason: 'Chưa có biểu phí gửi xe chính thức trực tuyến; để trống theo quy tắc không tự gán 0đ.',
      },
    ],
  },
  'b3dd2a06-982c-4c8b-9994-cce9c6ee325e': {
    name: 'Bến phà Tuần Châu',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cổng TTĐT tỉnh Quảng Ninh & Báo Quảng Ninh',
    primarySourceUrl: 'https://quangninh.gov.vn',
    corroboratingUrls: [
      'https://baoquangninh.vn',
      'https://www.openstreetmap.org/node/3559335899',
    ],
    address: 'Đường Ngọc Châu, Khu cảng Tuần Châu, Phường Tuần Châu, TP. Hạ Long, Quảng Ninh',
    website: null,
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'verified',
    openingHoursSummary:
      'Tuyến phà Tuần Châu – Gia Luận (Cát Bà): Mùa thấp điểm (01/10–15/04) xuất bến Tuần Châu 07:30, 11:30, 15:00 (chiều Gia Luận về 09:00, 13:00, 16:00); Mùa cao điểm (16/04–30/09) xuất bến 07:30, 09:00, 11:30, 13:00, 15:00',
    openingHoursNote:
      'Lịch xuất bến thực tế có thể điều chỉnh theo thủy triều và điều kiện thời tiết trên vịnh.',
    curatedMissingFields: [
      {
        field: 'ferry_fare_tariff',
        label: 'Biểu giá vé qua phà theo hành khách & phương tiện',
        status: 'chưa xác minh',
        reason: 'Vé qua phà bán trực tiếp tại quầy bến phà, chưa có cổng biểu giá trực tuyến chính thức năm 2026 của đơn vị khai thác bến; giữ trạng thái thiếu.',
      },
    ],
  },
  'c9b10862-6f4a-5d91-9e52-674066843001': {
    name: 'Cung Quy hoạch, Hội chợ, Triển lãm và Văn hóa tỉnh Quảng Ninh',
    checkedDate: '2026-12-02',
    primarySourceName: 'Cổng TTĐT tỉnh Quảng Ninh & Cục Du lịch Quốc gia Việt Nam',
    primarySourceUrl: 'https://quangninh.gov.vn',
    corroboratingUrls: [
      'https://vietnamtourism.gov.vn',
      'https://baoquangninh.vn',
      'https://www.openstreetmap.org/way/674066843',
    ],
    address: 'Đường Trần Quốc Nghiễn, Phường Hồng Hải, TP. Hạ Long, Quảng Ninh',
    website: null,
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'unverified',
    openingHoursSummary: null,
    openingHoursNote:
      'Khuôn viên kiến trúc ngoài trời mở tự do; không gian trưng bày quy hoạch và hội chợ trong nhà mở theo lịch sự kiện từng đợt của tỉnh.',
    curatedMissingFields: [
      {
        field: 'indoor_exhibition_hours',
        label: 'Giờ mở cửa khu trưng bày trong nhà',
        status: 'chưa xác minh',
        reason: 'Hoạt động theo lịch hội chợ, triển lãm chuyên đề từng đợt của tỉnh Quảng Ninh, chưa có khung giờ mở cửa cố định hàng ngày trên cổng chính thức.',
      },
      {
        field: 'ticket_price',
        label: 'Giá vé vào cửa khu triển lãm',
        status: 'chưa xác minh',
        reason: 'Các kỳ hội chợ OCOP/triển lãm chung thường mở tự do nhưng sự kiện chuyên đề áp dụng quy định riêng; giữ trống theo quy tắc không tự gán 0đ.',
      },
    ],
  },
  '9974ff88-5418-5867-ae49-1b72e0f0861f': {
    name: 'Cầu Rồng',
    checkedDate: '2026-11-27',
    primarySourceName: 'Cổng Du lịch TP. Đà Nẵng (Danang Fantasticity)',
    primarySourceUrl: 'https://danangfantasticity.com/cac-cay-cau/cau-rong',
    corroboratingUrls: ['https://www.openstreetmap.org/way/694831926'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: '0đ — Miễn phí tham quan và xem trình diễn phun lửa, phun nước',
    ticketTiers: 'Xác nhận miễn phí theo cổng thông tin Sở Du lịch TP. Đà Nẵng.',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Lưu thông 24/7; Phun lửa & phun nước lúc 21:00 tối Thứ Sáu, Thứ Bảy, Chủ Nhật và ngày Lễ lớn',
    openingHoursNote: null,
    curatedMissingFields: [
      {
        field: 'tue_wed_fire_show_proposal',
        label: 'Đề xuất phun lửa thêm tối Thứ Ba & Thứ Tư từ 01/12/2026',
        status: 'chưa xác minh',
        reason: 'Mới ở bước lấy ý kiến đề xuất, chưa có quyết định phê duyệt chính thức tính đến ngày 27/11/2026.',
      },
    ],
  },
  '2f202acf-c2bb-526a-9803-aaca142ffdad': {
    name: 'Bãi biển Mỹ Khê',
    checkedDate: '2026-11-27',
    primarySourceName: 'Báo Chính phủ & Cổng TP. Đà Nẵng',
    primarySourceUrl: 'https://baochinhphu.vn/gia-thu-tien-dich-vu-tai-cac-khu-nha-tam-nuoc-ngot-ven-bien-10277983.htm',
    corroboratingUrls: ['https://www.openstreetmap.org/relation/19000664'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: '0đ — Miễn phí xuống bãi biển và tắm biển',
    ticketTiers: 'Phí dịch vụ phụ trợ (tắm nước ngọt, gửi xe) thu riêng tại các điểm dịch vụ ven biển.',
    openingHoursStatus: 'verified',
    openingHoursSummary: 'Bãi biển mở 24/7; Trực cứu hộ tắm biển mùa đông (01/10–14/03): 05:00–18:30; Mùa hè (15/03–30/09): 04:30–19:00',
    openingHoursNote: null,
    curatedMissingFields: [],
  },
  '6f758ad7-5685-57b5-9913-d28e15bdb7c5': {
    name: 'Ngũ Hành Sơn',
    checkedDate: '2026-11-27',
    primarySourceName: 'BQL Danh thắng Ngũ Hành Sơn',
    primarySourceUrl: 'https://nguhanhson.org/',
    corroboratingUrls: ['https://www.openstreetmap.org/relation/8552348'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Ngọn Thủy Sơn: Người lớn 40.000đ · HS–SV 10.000đ · Trẻ <6 tuổi 0đ (Động Âm Phủ bán riêng: NL 20.000đ, HS–SV 7.000đ; Thang máy: 15.000đ/lượt)',
    ticketTiers: 'Niêm yết chính thức trên cổng BQL Danh thắng Ngũ Hành Sơn.',
    openingHoursStatus: 'verified',
    openingHoursSummary: '07:00–17:00 hàng ngày',
    openingHoursNote: null,
    curatedMissingFields: [],
  },
  'a24d48ff-59d6-5e53-af77-36448e60d1cc': {
    name: 'Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng',
    checkedDate: '2026-11-27',
    primarySourceName: 'Bảo tàng Điêu khắc Chăm Đà Nẵng',
    primarySourceUrl: 'https://chammuseum.vn/ve-tham-quan/',
    corroboratingUrls: ['https://chammuseum.vn/', 'https://www.openstreetmap.org/way/302872188'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Vé tiêu chuẩn: 60.000đ/lượt · Ưu đãi (thường trú ĐN & SV): 20.000đ/lượt · Trẻ <16 tuổi, NCT >=60 tuổi: 0đ',
    ticketTiers: 'Thuyết minh tự động chamaudio.com miễn phí (0đ).',
    openingHoursStatus: 'verified',
    openingHoursSummary: '07:00–17:00 hàng ngày',
    openingHoursNote: null,
    curatedMissingFields: [],
  },
  '5fc0994a-e578-4a25-b375-7f079e6dc3ba': {
    name: 'Chùa Linh Ứng',
    checkedDate: '2026-11-27',
    primarySourceName: 'BQL Danh thắng Ngũ Hành Sơn',
    primarySourceUrl: 'https://nguhanhson.org/',
    corroboratingUrls: ['https://www.openstreetmap.org/way/1205388457'],
    ticketPriceStatus: 'route_shared',
    ticketPriceSummary: 'Không thu vé riêng tại chùa; nằm trong khu kiểm soát vé Ngọn Thủy Sơn (Người lớn 40.000đ, HS–SV 10.000đ)',
    ticketTiers: 'Chi nhánh Chùa Linh Ứng Non Nước (Ngũ Hành Sơn).',
    openingHoursStatus: 'unverified',
    openingHoursSummary: null,
    openingHoursNote: 'Khu Thủy Sơn đón khách 07:00–17:00; giờ mở cửa nội tự riêng của chùa chưa xác minh.',
    curatedMissingFields: [
      {
        field: 'opening_hours_pagoda_internal',
        label: 'Giờ đóng/mở chánh điện riêng của chùa',
        status: 'chưa xác minh',
        reason: 'Chưa có thông báo trực tuyến riêng ngoài khung giờ bán vé khu Thủy Sơn (07:00–17:00).',
      },
    ],
  },
  '987f490f-b1c7-42cf-b92e-300d57fd8d5f': {
    name: 'Sun World Bà Nà Hills',
    checkedDate: '2026-11-27',
    primarySourceName: 'Sun World Ba Na Hills',
    primarySourceUrl: 'https://sunworld.vn/operations',
    corroboratingUrls: [
      'https://sunworld.vn/vi/banahills',
      'https://booking.sunworld.vn/catalog?location=BaNaHills&date=2026-11-27',
    ],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Khách ngoại tỉnh: Người lớn 1.000.000đ, TE/NCT 800.000đ · Thường trú Đà Nẵng: Người lớn 650.000đ, TE/NCT 550.000đ · Trẻ <1m: 0đ',
    ticketTiers: 'Combo buffet, Hầm rượu Debay và Bảo tàng Tượng Sáp thu riêng.',
    openingHoursStatus: 'verified',
    openingHoursSummary: '08:00–22:00 hàng ngày',
    openingHoursNote: 'Một số trò chơi/ga cáp bảo trì luân phiên theo bảng vận hành ngày 27/11/2026.',
    curatedMissingFields: [],
  },
  'cb6cce60-8270-5f43-b9f7-42de2d7d7da3': {
    name: 'Bảo tàng Đà Nẵng',
    checkedDate: '2026-11-27',
    primarySourceName: 'Bảo tàng Đà Nẵng',
    primarySourceUrl: 'https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/',
    corroboratingUrls: ['https://baotangdanang.vn/', 'https://www.openstreetmap.org/way/1368599361'],
    ticketPriceStatus: 'verified',
    ticketPriceSummary: 'Vé tiêu chuẩn: 50.000đ/lượt · Ưu đãi (thường trú ĐN/QN & SV): 20.000đ/lượt · Trẻ <16 tuổi, NCT >=60 tuổi: 0đ',
    ticketTiers: 'Áp dụng tại cơ sở mới 42–44 Bạch Đằng & 31 Trần Phú.',
    openingHoursStatus: 'verified',
    openingHoursSummary: '08:00–17:00 hàng ngày (mở cả 7 ngày/tuần)',
    openingHoursNote: null,
    curatedMissingFields: [],
  },
  '62a874a9-13e2-44d2-95b5-30e980b98965': {
    name: 'Bánh Xèo Bà Dưỡng',
    checkedDate: '2026-11-30',
    primarySourceName: 'Visit Da Nang & OpenStreetMap (đối chiếu 2 nguồn)',
    primarySourceUrl: 'https://visitdanang.travel/vi/banh-xeo-ba-duong',
    corroboratingUrls: ['https://www.openstreetmap.org/node/4541527689'],
    ticketPriceStatus: 'unverified',
    ticketPriceSummary: null,
    ticketTiers: null,
    openingHoursStatus: 'partial_conflict',
    openingHoursSummary: '09:30–21:00 (Visit Da Nang) · Mo-Su 09:30-21:30 (OpenStreetMap)',
    openingHoursNote:
      'Hai nguồn ghi giờ đóng cửa khác nhau (kiểm tra ngày 30/11/2026): Chuyên trang Du lịch Đà Nẵng Visit Da Nang (https://visitdanang.travel/vi/banh-xeo-ba-duong) ghi 09:30–21:00; OpenStreetMap (https://www.openstreetmap.org/node/4541527689, khảo sát thực địa 30/10/2026) ghi Mo-Su 09:30-21:30. Từ sau 21:00 chưa thể khẳng định chắc chắn còn phục vụ nên cần xác nhận trước khi đến.',
    curatedMissingFields: [
      {
        field: 'closing_time_conflict',
        label: 'Giờ đóng cửa buổi tối (21:00 hay 21:30)',
        status: 'chưa xác minh',
        reason:
          'Visit Da Nang (https://visitdanang.travel/vi/banh-xeo-ba-duong, kiểm tra 30/11/2026) ghi đóng cửa lúc 21:00 trong khi OpenStreetMap (https://www.openstreetmap.org/node/4541527689, kiểm tra 30/11/2026) ghi 21:30; cần gọi xác nhận trước khi đến sau 21:00.',
      },
      {
        field: 'restaurant_price_range',
        label: 'Khoảng giá món ăn hiện hành',
        status: 'chưa xác minh',
        reason: 'Quán chưa công bố bảng giá trực tuyến chính thức năm 2026.',
      },
    ],
  },
};

export function buildPlaceOperationalProvenance(params: {
  placeId: string;
  trustedReviewCount: number;
  hasPhone: boolean;
}): PlaceOperationalProvenance | null {
  const seed = CURATED_LO1_POI_PROVENANCE[params.placeId];
  if (!seed) return null;

  const missing: MissingOrUnverifiedFieldItem[] = [];
  if (params.trustedReviewCount === 0) {
    missing.push({
      field: 'visitor_reviews',
      label: 'Đánh giá của khách',
      status: 'chưa có dữ liệu',
      reason: 'Hiện chưa có đánh giá xác thực của khách trong dữ liệu hệ thống.',
    });
  }
  for (const item of seed.curatedMissingFields) {
    missing.push(item);
  }
  if (!params.hasPhone) {
    missing.push({
      field: 'phone',
      label: 'Số điện thoại liên hệ trực tiếp',
      status: 'còn thiếu',
      reason: 'Chưa có số điện thoại xác minh trong dữ liệu hiện có.',
    });
  }

  return {
    checkedDate: seed.checkedDate,
    checkedDateDisplay: formatCheckedDateVi(seed.checkedDate),
    primarySourceName: seed.primarySourceName,
    primarySourceUrl: seed.primarySourceUrl,
    corroboratingUrls: seed.corroboratingUrls,
    address: seed.address ?? null,
    website: seed.website ?? null,
    ticketPriceStatus: seed.ticketPriceStatus,
    ticketPriceSummary: seed.ticketPriceSummary,
    ticketTiers: seed.ticketTiers,
    openingHoursStatus: seed.openingHoursStatus,
    openingHoursSummary: seed.openingHoursSummary,
    openingHoursNote: seed.openingHoursNote,
    missingOrUnverifiedFields: missing,
  };
}
