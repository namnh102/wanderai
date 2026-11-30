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
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _StubPlaceRepo implements PlaceRepository {
  final Map<String, PlaceModel> placesById;
  _StubPlaceRepo(this.placesById);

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
    final resp = scriptedResponses[
        _idx < scriptedResponses.length ? _idx : scriptedResponses.length - 1];
    _idx++;
    return resp;
  }
}

void main() {
  testWidgets(
    'Wandy POI Experience Videos: switches Bánh Xèo Bà Dưỡng -> Bảo tàng Quảng Ninh, shows missing YOUTUBE_API_KEY, "Video đã chọn" badge, channel names, and opens source URL via "Mở nguồn"',
    (tester) async {
      final bxbd = PlaceModel.fromJson(const {
        'id': '62a874a9-13e2-44d2-95b5-30e980b98965',
        'name': 'Bánh Xèo Bà Dưỡng',
        'address':
            '23 Kiệt 280 Hoàng Diệu, Phường Bình Hiên, Quận Hải Châu, TP. Đà Nẵng',
        'latitude': 16.0588034,
        'longitude': 108.2160349,
        'rating': null,
        'reviewCount': 0,
        'reviews': <dynamic>[],
        'isVerified': true,
        'provenanceCount': 1,
        'category': {'name': 'restaurant'},
        'destination': {'name': 'Đà Nẵng'},
        'openingHours': 'Mo-Su 09:30-21:30',
      });

      final btqn = PlaceModel.fromJson(const {
        'id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
        'name': 'Bảo tàng Quảng Ninh',
        'address':
            'Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long, Quảng Ninh',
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
      });

      final openedUrls = <Uri>[];

      final chatRepo = _CapturingChatRepo([
        ChatResponse.fromJson(const {
          'reply':
              'Hiện thiếu cấu hình `YOUTUBE_API_KEY` để tìm kiếm video trực tiếp trên YouTube cho **Bánh Xèo Bà Dưỡng**. Dưới đây là **3 Video đã chọn**:',
          'session_id': 'sess-bxbd-1',
          'tools_used': ['search_poi_experience_videos'],
          'sources': ['https://www.openstreetmap.org/node/4541527689'],
          'retrieval_status': 'ok',
          'videos': [
            {
              'title':
                  'Bánh Xèo Bà Dưỡng hơn 30 năm là thương hiệu “đinh” nằm top Đặc Sản Đà Nẵng',
              'channel_name': 'Mẹ Tấm Channel',
              'url': 'https://www.youtube.com/watch?v=ykVyYHrx9ck',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
            {
              'title':
                  'Crispy Vietnamese Pancakes in Da Nang – Bánh Xèo Bà Dưỡng',
              'channel_name': 'Go2Travel',
              'url': 'https://www.youtube.com/watch?v=4WlhP5gPKjw',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
            {
              'title':
                  'So Sánh Bánh Xèo Nổi Tiếng Đà Nẵng Bà Dưỡng Và Bà Ngọc Quán Nào Ngon Hơn?',
              'channel_name': 'Duc Nguyen TV',
              'url': 'https://www.youtube.com/watch?v=cUJYSQw1PHM',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
          ],
          'video_trace': {
            'place_id': '62a874a9-13e2-44d2-95b5-30e980b98965',
            'place_name': 'Bánh Xèo Bà Dưỡng',
            'city': 'Đà Nẵng',
            'address':
                '23 Kiệt 280 Hoàng Diệu, Phường Bình Hiên, Quận Hải Châu, TP. Đà Nẵng',
            'actual_query':
                'Bánh Xèo Bà Dưỡng 23 Kiệt 280 Hoàng Diệu, Phường Bình Hiên, Quận Hải Châu Đà Nẵng video trải nghiệm',
            'tool_called': 'search_poi_experience_videos',
            'search_mode': 'curated_fallback',
            'missing_config': ['YOUTUBE_API_KEY'],
            'urls_returned': [
              'https://www.youtube.com/watch?v=ykVyYHrx9ck',
              'https://www.youtube.com/watch?v=4WlhP5gPKjw',
              'https://www.youtube.com/watch?v=cUJYSQw1PHM',
            ],
          },
        }),
        ChatResponse.fromJson(const {
          'reply':
              'Hiện thiếu cấu hình `YOUTUBE_API_KEY` để tìm kiếm video trực tiếp trên YouTube cho **Bảo tàng Quảng Ninh**. Dưới đây là **3 Video đã chọn**:',
          'session_id': 'sess-btqn-2',
          'tools_used': ['search_poi_experience_videos'],
          'sources': ['https://baotangthuvienquangninh.vn/vi'],
          'retrieval_status': 'ok',
          'videos': [
            {
              'title':
                  'Bên Trong Bảo Tàng Quảng Ninh: "Viên Ngọc Đen" Giữa Lòng Hạ Long Có Gì Bí Ẩn?',
              'channel_name': 'KBN TRIPPY',
              'url': 'https://www.youtube.com/watch?v=AbYeQMHBRnY',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
            {
              'title': 'Khám phá Bảo tàng Quảng Ninh - Bên trong có gì?',
              'channel_name': 'Người Lang Thang',
              'url': 'https://www.youtube.com/watch?v=NsuIEyi2ZWY',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
            {
              'title': 'Bảo tàng Quảng Ninh - điểm nhấn bên bờ di sản | QTV',
              'channel_name': 'Quảng Ninh TV',
              'url': 'https://www.youtube.com/watch?v=uWByhZHTCnM',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
          ],
          'video_trace': {
            'place_id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
            'place_name': 'Bảo tàng Quảng Ninh',
            'city': 'Hạ Long',
            'address':
                'Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long, Quảng Ninh',
            'actual_query':
                'Bảo tàng Quảng Ninh Đường Trần Quốc Nghiễn, Phường Hồng Gai Hạ Long video trải nghiệm',
            'tool_called': 'search_poi_experience_videos',
            'search_mode': 'curated_fallback',
            'missing_config': ['YOUTUBE_API_KEY'],
            'urls_returned': [
              'https://www.youtube.com/watch?v=AbYeQMHBRnY',
              'https://www.youtube.com/watch?v=NsuIEyi2ZWY',
              'https://www.youtube.com/watch?v=uWByhZHTCnM',
            ],
          },
        }),
      ]);

      final router = GoRouter(
        initialLocation: '/places/${bxbd.id}',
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
              _StubPlaceRepo({bxbd.id: bxbd, btqn.id: btqn}),
            ),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              openedUrls.add(uri);
              return true;
            }),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open Bánh Xèo Bà Dưỡng -> Hỏi Wandy -> ask "Có video trải nghiệm ở đây không?"
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Bánh Xèo Bà Dưỡng'), findsOneWidget);

      await tester.tap(find.text('Có video trải nghiệm ở đây không?'));
      await tester.pumpAndSettle();

      expect(chatRepo.captured.length, 1);
      expect(chatRepo.captured[0].placeId, bxbd.id);
      expect(
        chatRepo.captured[0].message,
        'Có video trải nghiệm ở đây không?',
      );
      expect(find.textContaining('YOUTUBE_API_KEY'), findsWidgets);
      expect(find.text('Video đã chọn'), findsNWidgets(3));
      expect(find.text('Kênh: Mẹ Tấm Channel'), findsOneWidget);
      expect(find.text('Kênh: Go2Travel'), findsOneWidget);
      expect(find.text('Kênh: Duc Nguyen TV'), findsOneWidget);
      expect(find.text('Mở nguồn'), findsNWidgets(3));

      // Tap first "Mở nguồn" button -> launches YouTube URL
      await tester.ensureVisible(find.text('Mở nguồn').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mở nguồn').first);
      await tester.pumpAndSettle();
      expect(
        openedUrls.last.toString(),
        'https://www.youtube.com/watch?v=ykVyYHrx9ck',
      );

      // 2. Switch POI to Bảo tàng Quảng Ninh -> Hỏi Wandy -> same question
      router.go('/places/${btqn.id}');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsOneWidget);

      await tester.tap(find.text('Có video trải nghiệm ở đây không?').first);
      await tester.pumpAndSettle();

      expect(chatRepo.captured.length, 2);
      expect(chatRepo.captured[1].placeId, btqn.id);
      expect(chatRepo.captured[1].sessionId, isNull);
      expect(find.text('Kênh: KBN TRIPPY'), findsOneWidget);
      expect(find.text('Kênh: Người Lang Thang'), findsOneWidget);
      expect(find.text('Kênh: Quảng Ninh TV'), findsOneWidget);
    },
  );

  test(
    'WandyVideoTrace & WandyVideoItem parse video_id, provider_response, and quota_exceeded fallback',
    () {
      final resp = ChatResponse.fromJson(const {
        'reply': 'Đã hết hạn mức YouTube Data API v3',
        'session_id': 'sess-q1',
        'videos': [
          {
            'video_id': 'ykVyYHrx9ck',
            'title': 'Bánh Xèo Bà Dưỡng Đà Nẵng',
            'channel_name': 'Mẹ Tấm Channel',
            'url': 'https://www.youtube.com/watch?v=ykVyYHrx9ck',
            'source_mode': 'curated_fallback',
            'is_fallback': true,
            'badge_label': 'Video đã chọn',
            'open_button_label': 'Mở nguồn',
          },
        ],
        'video_trace': {
          'place_id': '62a874a9-13e2-44d2-95b5-30e980b98965',
          'place_name': 'Bánh Xèo Bà Dưỡng',
          'actual_query': 'Bánh Xèo Bà Dưỡng Đà Nẵng video trải nghiệm',
          'tool_called': 'search_poi_experience_videos',
          'search_mode': 'curated_fallback',
          'missing_config': <String>[],
          'fallback_reason': 'quota_exceeded',
          'provider_response': {
            'http_status': 403,
            'error_reason': 'quotaExceeded',
          },
          'video_ids_returned': ['ykVyYHrx9ck'],
          'urls_returned': ['https://www.youtube.com/watch?v=ykVyYHrx9ck'],
        },
      });

      expect(resp.videos.single.videoId, 'ykVyYHrx9ck');
      expect(resp.videos.single.badgeLabel, 'Video đã chọn');
      expect(resp.videoTrace?.fallbackReason, 'quota_exceeded');
      expect(resp.videoTrace?.videoIdsReturned, ['ykVyYHrx9ck']);
      expect(resp.videoTrace?.providerResponse?['error_reason'], 'quotaExceeded');
    },
  );
}
