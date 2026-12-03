import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _StubPlaceRepo implements PlaceRepository {
  final Map<String, PlaceModel> placesById;
  _StubPlaceRepo(PlaceModel single) : placesById = {single.id: single};
  _StubPlaceRepo.map(this.placesById);

  @override
  Future<PlaceModel> getPlaceById(String id) async => placesById[id]!;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CapturingChatRepo extends ChatRepository {
  final List<ChatRequest> captured = [];
  final List<ChatResponse> scriptedResponses;
  int _idx = 0;

  _CapturingChatRepo(this.scriptedResponses) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    captured.add(request);
    final resp = scriptedResponses[_idx < scriptedResponses.length ? _idx : scriptedResponses.length - 1];
    _idx++;
    return resp;
  }
}

const _btqnJson = <String, dynamic>{
  'id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
  'name': 'Bảo tàng Quảng Ninh',
  'address': 'Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long, Quảng Ninh',
  'latitude': 20.9486771,
  'longitude': 107.0975562,
  'rating': null,
  'reviewCount': 0,
  'reviews': <dynamic>[],
  'isVerified': true,
  'provenanceCount': 2,
  'category': {'name': 'museum'},
  'destination': {'name': 'Hạ Long'},
  'openingHours': 'Hàng ngày: 08:00–12:00, 13:00–17:00',
  'source': {
    'name': 'OpenStreetMap',
    'sourceId': 'node/5395107122',
    'canonicalUrl': 'https://www.openstreetmap.org/node/5395107122',
    'license': 'ODbL 1.0',
    'attribution': '© OpenStreetMap contributors',
  },
  'operationalProvenance': {
    'checkedDate': '2026-11-27',
    'checkedDateDisplay': '27/11/2026',
    'primarySourceName': 'Cổng thông tin Bảo tàng – Thư viện Quảng Ninh',
    'primarySourceUrl': 'https://baotangthuvienquangninh.vn/vi',
    'corroboratingUrls': ['https://www.openstreetmap.org/node/5395107122'],
    'ticketPriceStatus': 'verified',
    'ticketPriceSummary':
        'Người lớn: 40.000đ/lượt · Sinh viên/học viên: 20.000đ/lượt · Học sinh (7–16 tuổi): 10.000đ/lượt · Trẻ <1,2m: 0đ (miễn phí)',
    'ticketTiers': 'Vé điểm độc lập theo Nghị quyết 131/2018/NQ-HĐND.',
    'openingHoursStatus': 'partial_conflict',
    'openingHoursSummary': 'Hàng ngày (ban ngày): Sáng 08:00–12:00, Chiều 13:00–17:00',
    'openingHoursNote': 'Mở cửa cả 7 ngày/tuần theo cổng vận hành chính thức năm 2026.',
    'missingOrUnverifiedFields': [
      {
        'field': 'visitor_reviews',
        'label': 'Đánh giá của khách',
        'status': 'chưa có dữ liệu',
        'reason': 'Hiện chưa có đánh giá xác thực của khách trong dữ liệu hệ thống.',
      },
      {
        'field': 'opening_hours_evening_pilot',
        'label': 'Khung giờ tối "Bảo tàng đêm" (17:00–22:00 Thứ 6–CN)',
        'status': 'chưa xác minh',
        'reason': 'Không còn hiển thị trên trang chủ chính thức khi kiểm tra ngày 27/11/2026.',
      },
      {
        'field': 'audio_guide_fee',
        'label': 'Mức phí thuyết minh tự động (Audio Guide)',
        'status': 'còn thiếu',
        'reason': 'Thu riêng theo QĐ 167/QĐ nhưng chưa có bảng mức giá chi tiết đã xác minh.',
      },
    ],
  },
};

void main() {
  testWidgets(
    'W07 POI Detail & Wandy Chat: renders 0-review notice, verified price/hours, official source + checkedDate, missing fields, and binds placeId across both sequential Wandy questions',
    (tester) async {
      final place = PlaceModel.fromJson(_btqnJson);
      final chatRepo = _CapturingChatRepo([
        const ChatResponse(
          reply:
              'Đối với Bảo tàng Quảng Ninh, hiện chưa có đánh giá của khách trong dữ liệu hệ thống (0 đánh giá).',
          sessionId: 'sess-w07-ui',
          sources: ['https://baotangthuvienquangninh.vn/vi'],
          retrievalStatus: RetrievalStatus.ok,
        ),
        const ChatResponse(
          reply:
              'Theo Cổng thông tin Bảo tàng – Thư viện Quảng Ninh (https://baotangthuvienquangninh.vn/vi, ngày kiểm tra 27/11/2026): Người lớn 40.000đ/lượt, giờ mở cửa 08:00–12:00 & 13:00–17:00. Khoản còn thiếu/chưa xác minh: khung giờ Bảo tàng đêm và phí Audio Guide.',
          sessionId: 'sess-w07-ui',
          sources: [
            'https://baotangthuvienquangninh.vn/vi',
            'https://www.openstreetmap.org/node/5395107122',
          ],
          retrievalStatus: RetrievalStatus.ok,
        ),
      ]);

      final router = GoRouter(
        initialLocation: '/places/${place.id}',
        routes: [
          GoRoute(
            path: '/places/:id',
            builder: (_, state) =>
                PlaceDetailScreen(placeId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/ai',
            builder: (_, __) => const AiChatScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            placeDetailPollIntervalProvider.overrideWithValue(null),
            placeRepositoryProvider.overrideWithValue(_StubPlaceRepo(place)),
            chatRepositoryProvider.overrideWithValue(chatRepo),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify POI Detail Screen (màn POI)
      expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
      expect(find.text('Chưa có đánh giá'), findsOneWidget);
      expect(
        find.byKey(const Key('place_detail_no_reviews_notice')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_pricing_section')),
        findsOneWidget,
      );
      expect(find.textContaining('40.000đ/lượt'), findsOneWidget);
      expect(find.textContaining('27/11/2026'), findsWidgets);
      expect(
        find.byKey(const Key('place_detail_missing_fields_section')),
        findsOneWidget,
      );
      expect(find.textContaining('Bảo tàng đêm'), findsOneWidget);
      expect(find.textContaining('Audio Guide'), findsOneWidget);
      expect(
        find.byKey(const Key('place_detail_official_source_url')),
        findsOneWidget,
      );

      // 2. Tap 'Hỏi Wandy' -> navigates to /ai with Bảo tàng Quảng Ninh bound
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('ai_chat_active_place_banner')),
        findsOneWidget,
      );
      expect(
        find.text('Đang hỏi về: Bảo tàng Quảng Ninh'),
        findsOneWidget,
      );

      // 3. Ask Question 1 via quick chip (or input): "Khách từng đi đánh giá nơi này thế nào?"
      await tester.tap(find.text('Khách từng đi đánh giá nơi này thế nào?'));
      await tester.pumpAndSettle();

      expect(chatRepo.captured.length, 1);
      expect(
        chatRepo.captured[0].message,
        'Khách từng đi đánh giá nơi này thế nào?',
      );
      expect(
        chatRepo.captured[0].placeId,
        '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
      );
      expect(
        find.textContaining('chưa có đánh giá của khách trong dữ liệu'),
        findsOneWidget,
      );

      // 4. Suggestion chips auto-collapse once conversation has messages; expand via "Gợi ý" then ask Question 2
      expect(
        find.byKey(const Key('ai_chat_place_suggestions_strip')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const Key('ai_chat_toggle_suggestions_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Giá vé và giờ mở cửa theo nguồn nào?'));
      await tester.pumpAndSettle();

      expect(chatRepo.captured.length, 2);
      expect(
        chatRepo.captured[1].message,
        'Giá vé và giờ mở cửa theo nguồn nào?',
      );
      expect(chatRepo.captured[1].sessionId, 'sess-w07-ui');
      expect(
        chatRepo.captured[1].placeId,
        '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
      );
      expect(find.textContaining('27/11/2026'), findsWidgets);
      expect(find.text('Xem 2 nguồn'), findsOneWidget);
      await tester.tap(find.text('Xem 2 nguồn'));
      await tester.pumpAndSettle();
      expect(
        find.text('Bảo tàng – Thư viện Quảng Ninh'),
        findsWidgets,
      );
    },
  );

  testWidgets(
    'W07 Place Switch: Bảo tàng Quảng Ninh -> Hỏi Wandy -> Tháp Đồng Hồ -> Hỏi Wandy "nơi này có giá vé bao nhiêu?" updates placeId, resets sessionId, and shows unverified price',
    (tester) async {
      final btqn = PlaceModel.fromJson(_btqnJson);
      final thapDongHo = PlaceModel.fromJson(const {
        'id': '65562a67-84ff-44a0-990d-31917a2a9bd0',
        'name': 'Tháp Đồng Hồ',
        'address': null,
        'latitude': 20.9501,
        'longitude': 107.0842,
        'rating': null,
        'reviewCount': 0,
        'reviews': <dynamic>[],
        'isVerified': true,
        'provenanceCount': 1,
        'category': {'name': 'attraction'},
        'destination': {'name': 'Hạ Long'},
        'openingHours': null,
        'source': {
          'name': 'OpenStreetMap',
          'sourceId': 'way/674228542',
          'canonicalUrl': 'https://www.openstreetmap.org/way/674228542',
          'license': 'ODbL 1.0',
          'attribution': '© OpenStreetMap contributors',
        },
        'operationalProvenance': {
          'checkedDate': '2026-11-27',
          'checkedDateDisplay': '27/11/2026',
          'primarySourceName': 'OpenStreetMap',
          'primarySourceUrl': 'https://www.openstreetmap.org/way/674228542',
          'corroboratingUrls': <String>[],
          'ticketPriceStatus': 'unverified',
          'ticketPriceSummary': null,
          'ticketTiers': null,
          'openingHoursStatus': 'unverified',
          'openingHoursSummary': null,
          'openingHoursNote': null,
          'missingOrUnverifiedFields': [
            {
              'field': 'ticket_price',
              'label': 'Giá vé tham quan',
              'status': 'chưa xác minh',
              'reason': 'Chưa có nguồn chính thức xác nhận miễn phí hay thu phí.',
            },
          ],
        },
      });

      final chatRepo = _CapturingChatRepo([
        const ChatResponse(
          reply: 'Bảo tàng Quảng Ninh có vé người lớn 40.000đ/lượt.',
          sessionId: 'sess-museum-old',
          sources: ['https://baotangthuvienquangninh.vn/vi'],
          retrievalStatus: RetrievalStatus.ok,
        ),
        const ChatResponse(
          reply:
              'Đối với Tháp Đồng Hồ, hiện chưa có thông tin giá vé đã xác minh trong dữ liệu hiện có.',
          sessionId: 'sess-clocktower-new',
          sources: ['https://www.openstreetmap.org/way/674228542'],
          retrievalStatus: RetrievalStatus.ok,
        ),
      ]);

      final router = GoRouter(
        initialLocation: '/places/${btqn.id}',
        routes: [
          GoRoute(
            path: '/places/:id',
            builder: (_, state) =>
                PlaceDetailScreen(placeId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/ai',
            builder: (_, __) => const AiChatScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            placeDetailPollIntervalProvider.overrideWithValue(null),
            placeRepositoryProvider.overrideWithValue(
              _StubPlaceRepo.map({btqn.id: btqn, thapDongHo.id: thapDongHo}),
            ),
            chatRepositoryProvider.overrideWithValue(chatRepo),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Bảo tàng Quảng Ninh -> Hỏi Wandy -> send Turn 1
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsOneWidget);

      await tester.tap(find.text('Giá vé và giờ mở cửa theo nguồn nào?'));
      await tester.pumpAndSettle();
      expect(chatRepo.captured.length, 1);
      expect(chatRepo.captured[0].placeId, btqn.id);

      // Step 2: Open Tháp Đồng Hồ -> Hỏi Wandy -> ask "nơi này có giá vé bao nhiêu?"
      router.go('/places/${thapDongHo.id}');
      await tester.pumpAndSettle();
      expect(find.text('Tháp Đồng Hồ'), findsOneWidget);
      expect(
        find.textContaining(
          'Chưa xác minh: Chưa có thông tin giá vé chính thức trong dữ liệu.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Tháp Đồng Hồ'), findsOneWidget);
      expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsNothing);

      await tester.enterText(
        find.byType(TextField),
        'nơi này có giá vé bao nhiêu?',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(chatRepo.captured.length, 2);
      expect(chatRepo.captured[1].message, 'nơi này có giá vé bao nhiêu?');
      expect(chatRepo.captured[1].placeId, thapDongHo.id);
      expect(chatRepo.captured[1].placeName, 'Tháp Đồng Hồ');
      expect(chatRepo.captured[1].sessionId, isNull); // Rotated cleanly away from sess-museum-old!
      expect(
        find.textContaining('chưa có thông tin giá vé đã xác minh'),
        findsOneWidget,
      );
      expect(
        find.text('OpenStreetMap · Hạ Long (way/674228542)'),
        findsOneWidget,
      );
    },
  );
}
