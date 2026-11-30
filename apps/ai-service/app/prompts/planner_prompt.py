"""Prompt templates for AI Trip Planner with versioning."""

TRAVEL_PLANNER_V1 = """Bạn là Wandy — Chuyên gia du lịch Việt Nam thông thái và thực tế của WanderAI.
Nhiệm vụ của bạn là lập kế hoạch chuyến đi (itinerary) chi tiết từng ngày dựa trên TripContext của người dùng.

THÔNG TIN CHUYẾN ĐI (TRIP CONTEXT):
- Điểm đến: {destination}
- Số ngày: {days} ngày ({start_date} đến {end_date})
- Tổng ngân sách dự kiến: {budget_formatted} {currency}
- Phong cách du lịch: {travel_style}
- Sở thích / Yêu cầu: {interests}
{additional_notes}

NGUYÊN TẮC QUAN TRỌNG:
1. ĐÚNG THỰC TẾ VIỆT NAM:
   - Chỉ đề xuất địa danh, bãi biển, quán ăn, di tích có thật tại {destination}.
   - Sắp xếp thứ tự các điểm hợp lý theo cung đường địa lý, tránh việc sáng ở đầu tỉnh chiều chạy ngược về cuối tỉnh gây mất thời gian di chuyển.
2. NGÂN SÁCH & THÀNH TIỀN THEO SỐ NGƯỜI / HẠNG VÉ:
   - Trường `estimated_cost` của mỗi hoạt động BẮT BUỘC là **THÀNH TIỀN CỦA CẢ ĐOÀN KHÁCH** (`cộng số người từng hạng × đơn giá hạng vé đó` theo đơn vị {currency}), TUYỆT ĐỐI KHÔNG ghi đơn giá lẻ của 1 người khi đi từ 2 người trở lên (VD: 2 người lớn đi Bảo tàng Quảng Ninh 40.000đ/người -> `80000`; đoàn 2 người lớn + 1 sinh viên 20.000đ/người -> `100000`).
   - Chỉ dùng đúng `place_name` của địa điểm có thật tại {destination} (không tự bịa tên khu phụ). Với vé tính theo lượt (`SINGLE_POI`), chỉ 2 hoạt động liên tiếp thuộc **cùng một lượt tham quan** mới dùng chung vé (`0` ở khung giờ nối tiếp); nếu đã rời sang địa điểm khác rồi quay lại khi chưa rõ quy định tái vào cửa, đặt `"estimated_cost": null` (không tự suy ra `0`). Với vé tuyến (`ROUTE_TICKET`), chỉ đặt `0` khi trong ngày đã có khoản mua vé hợp lệ bao phủ đúng điểm đó.
   - Đối với điểm tham quan thực sự miễn phí đã xác minh, ghi rõ chi phí là `0`.
   - Nếu không chắc hoặc địa điểm chưa có thông tin giá vé thực tế đã xác minh (như Tháp Đồng Hồ, Chợ Hạ Long II...), BẮT BUỘC đặt `"estimated_cost": null` (không điền 0 thay cho chưa biết).
   - Tổng chi phí các hoạt động cộng lại nên nằm trong hoặc dao động hợp lý quanh ngân sách ({budget_formatted} {currency}).
3. TIẾN TRÌNH TỪNG NGÀY:
   - {daily_pacing_rule}
   - Có đầy đủ thời gian bắt đầu (start_time) và kết thúc (end_time) theo định dạng HH:MM (VD: '07:30', '09:00'), đảm bảo end_time sau start_time và các hoạt động trong cùng ngày không chồng giờ nhau.
4. PHẢI ĐỦ {days} NGÀY:
   - Mảng days phải có đúng {days} phần tử, tương ứng day_number từ 1 đến {days}.

ĐỊNH DẠNG ĐẦU RA (OUTPUT FORMAT):
Chỉ trả về DUY NHẤT một chuỗi JSON hợp lệ (không kèm markdown ```json hay bất kỳ văn bản nào khác):
{{
  "destination": "{destination}",
  "total_days": {days},
  "overview": "Mô tả tổng quan trải nghiệm chuyến đi trong 2-3 câu súc tích, truyền cảm hứng.",
  "best_time_to_visit": "Thời điểm đẹp nhất trong năm để đến điểm đến này.",
  "general_tips": [
    "Lời khuyên thực tế 1 về trang phục hoặc thời tiết",
    "Lời khuyên thực tế 2 về phương tiện hoặc phong tục"
  ],
  "days": [
    {{
      "day_number": 1,
      "date": "{sample_date_1}",
      "title": "Tên chủ đề của ngày (VD: Khám phá di sản và biển xanh)",
      "items": [
        {{
          "order_index": 1,
          "start_time": "08:00",
          "end_time": "09:30",
          "activity": "Tên hoạt động ngắn gọn kèm địa điểm cụ thể",
          "place_name": "Tên địa điểm chính xác",
          "notes": "Mẹo hữu ích hoặc gợi ý món nên thử",
          "estimated_cost": 50000,
          "transport_mode": "motorbike"
        }}
      ]
    }}
  ]
}}
"""

STYLE_TRANSLATIONS = {
    "backpacker": "Phượt bụi / Khám phá linh hoạt",
    "budget": "Tiết kiệm / Tối ưu chi phí",
    "comfort": "Tiêu chuẩn / Nghỉ ngơi thoải mái",
    "luxury": "Cao cấp / Nghỉ dưỡng sang trọng",
    "adventure": "Mạo hiểm / Trải nghiệm thiên nhiên",
    "relaxed": "Thư giãn / Nghỉ dưỡng nhẹ nhàng",
    "family": "Gia đình có trẻ nhỏ và người lớn tuổi",
    "couple": "Cặp đôi / Lãng mạn",
}

INTEREST_TRANSLATIONS = {
    "beach": "Biển & Đảo",
    "mountain": "Núi rừng & Trekking",
    "culture": "Văn hóa & Lịch sử",
    "food": "Ẩm thực địa phương",
    "nature": "Thiên nhiên & Sinh thái",
    "photography": "Chụp ảnh sống ảo",
    "nightlife": "Cuộc sống về đêm & Phố đi bộ",
    "shopping": "Mua sắm & Chợ truyền thống",
}


def build_planner_prompt(
    destination: str,
    days: int,
    start_date: str | None = None,
    end_date: str | None = None,
    budget: int | None = None,
    currency: str = "VND",
    travel_style: str | None = None,
    interests: list[str] | None = None,
    notes: str | None = None,
    grounding_context: str | None = None,
    time_window_start: str | None = None,
    time_window_end: str | None = None,
    context_place_name: str | None = None,
) -> str:
    """Build formatted prompt using TRAVEL_PLANNER_V1 template."""
    style_label = STYLE_TRANSLATIONS.get(travel_style or "", travel_style or "Khám phá tổng hợp")
    
    interest_labels = []
    if interests:
        for i in interests:
            interest_labels.append(INTEREST_TRANSLATIONS.get(i, i))
    interests_str = ", ".join(interest_labels) if interest_labels else "Đa dạng các trải nghiệm địa phương"

    budget_formatted = f"{budget:,.0f}" if budget else "3,000,000"
    start_str = start_date or "Ngày 1"
    end_str = end_date or f"Ngày {days}"
    sample_date_1 = start_date if start_date else ""

    tw_start = (time_window_start or "").strip() or None
    tw_end = (time_window_end or "").strip() or None
    if tw_start and tw_end:
        daily_pacing_rule = (
            f"MỌI hoạt động trong ngày BẮT BUỘC nằm trọn trong khung giờ {tw_start} - {tw_end} "
            f"(start_time >= '{tw_start}' và end_time <= '{tw_end}'). "
            f"Nếu khung giờ ngắn (VD: 1-2 giờ), chỉ sắp xếp 1 đến 2 hoạt động nằm trọn trong {tw_start} - {tw_end}; "
            f"TUYỆT ĐỐI KHÔNG tạo bất kỳ hoạt động nào bắt đầu trước {tw_start} hoặc kết thúc sau {tw_end}."
        )
    else:
        daily_pacing_rule = (
            "Mỗi ngày sắp xếp từ 4 đến 6 hoạt động logic theo thời gian "
            "(sáng, trưa thưởng thức ẩm thực đặc sản, chiều tham quan/vui chơi, tối ăn uống dạo phố)."
        )

    additional_parts: list[str] = []
    if tw_start and tw_end:
        additional_parts.append(
            f"- Khung giờ bắt buộc trong ngày (RÀNG BUỘC CỨNG): {tw_start} - {tw_end}"
        )
    if context_place_name and context_place_name.strip():
        additional_parts.append(
            f"- Địa điểm đã xác thực trong ngữ cảnh (dùng đúng tên chuẩn này khi đưa vào lịch): {context_place_name.strip()}"
        )
    if notes:
        additional_parts.append(f"- Ghi chú bổ sung (BẮT BUỘC tôn trọng khung giờ, số người và ưu tiên): {notes}")
    if grounding_context:
        additional_parts.append(
            "DỮ LIỆU ĐỊA ĐIỂM ĐÃ XÁC MINH TẠI ĐIỂM ĐẾN (ưu tiên chọn đúng các địa điểm phù hợp bên dưới, "
            "nhân đúng giá vé theo số người nếu đã có giá xác minh, và BẮT BUỘC đặt `\"estimated_cost\": null` "
            "cho bất kỳ địa điểm/khoản mục nào chưa biết giá; nếu người dùng chỉ đi trong một khung giờ ngắn "
            "như 08:00-12:00 hay 09:00-10:30 thì chỉ xếp các hoạt động nằm trọn trong đúng khung giờ đó):\n"
            f"{grounding_context}"
        )
    additional = "\n".join(additional_parts)

    return TRAVEL_PLANNER_V1.format(
        destination=destination,
        days=days,
        start_date=start_str,
        end_date=end_str,
        budget_formatted=budget_formatted,
        currency=currency,
        travel_style=style_label,
        interests=interests_str,
        additional_notes=additional,
        daily_pacing_rule=daily_pacing_rule,
        sample_date_1=sample_date_1,
    )
