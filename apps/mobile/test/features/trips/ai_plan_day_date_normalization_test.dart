import 'package:flutter_test/flutter_test.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';

void main() {
  group('AiPlanDayModel.toBulkDayJson date normalization', () {
    test('omits non-ISO LLM day labels like "Ngày 1" on dateless trips', () {
      const day = AiPlanDayModel(
        dayNumber: 1,
        date: 'Ngày 1',
        title: 'Dấu ấn Văn hóa bên Vịnh Kỳ quan',
        items: [
          AiPlanItemModel(
            orderIndex: 1,
            activity: 'Tham quan Bảo tàng Quảng Ninh',
            startTime: '09:00',
            endTime: '10:15',
            estimatedCost: 80000,
          ),
        ],
      );

      final json = day.toBulkDayJson();
      expect(json.containsKey('date'), isFalse);
      expect(json['dayNumber'], 1);
      expect(json['title'], 'Dấu ấn Văn hóa bên Vịnh Kỳ quan');
    });

    test('preserves valid YYYY-MM-DD calendar date', () {
      const day = AiPlanDayModel(
        dayNumber: 1,
        date: '2026-12-01',
        title: 'Ngày 1: Hạ Long',
      );

      final json = day.toBulkDayJson();
      expect(json['date'], '2026-12-01');
    });
  });
}
