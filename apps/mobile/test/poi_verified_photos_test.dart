import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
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

final Uint8List _k1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// ImageProvider whose stream never completes until [completer] finishes,
/// allowing deterministic verification that chat text & actions render immediately while loading.
class _PendingTestImageProvider extends ImageProvider<_PendingTestImageProvider> {
  final String tag;
  final Completer<Uint8List> completer;

  const _PendingTestImageProvider(this.tag, this.completer);

  @override
  Future<_PendingTestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_PendingTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _PendingTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_loadAsync(decode));
  }

  Future<ImageInfo> _loadAsync(ImageDecoderCallback decode) async {
    final bytes = await completer.future;
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer);
    final frame = await codec.getNextFrame();
    return ImageInfo(image: frame.image);
  }

  @override
  bool operator ==(Object other) =>
      other is _PendingTestImageProvider && other.tag == tag;

  @override
  int get hashCode => tag.hashCode;
}

/// ImageProvider that deterministically fails to simulate 1 broken image URL.
class _FailingTestImageProvider extends ImageProvider<_FailingTestImageProvider> {
  final String url;
  const _FailingTestImageProvider(this.url);

  @override
  Future<_FailingTestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_FailingTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _FailingTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      Future<ImageInfo>.error(StateError('Simulated 404 image failure: $url')),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _FailingTestImageProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

class _StubPlaceRepo implements PlaceRepository {
  final Map<String, PlaceModel> placesById;
  _StubPlaceRepo(this.placesById);

  @override
  Future<PlaceModel> getPlaceById(String id) async => placesById[id]!;

  @override
  Future<List<PlaceModel>> getPlaces({
    int page = 1,
    int limit = 50,
    String? search,
    String? category,
    String? destinationId,
    bool verifiedOnly = true,
  }) async {
    final all = placesById.values.toList();
    if (search == null || search.trim().isEmpty) return all;
    final q = search.trim().toLowerCase();
    return all.where((p) => p.name.toLowerCase().contains(q)).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DeferredChatRepo extends ChatRepository {
  final Future<ChatResponse> Function(ChatRequest req) handler;
  final List<ChatRequest> captured = [];

  _DeferredChatRepo(this.handler) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) {
    captured.add(request);
    return handler(request);
  }
}

void main() {
  test(
    'ChatResponse backward compatibility: legacy payloads without optional photo fields still parse cleanly',
    () {
      final legacy = ChatResponse.fromJson(const {
        'reply': 'Xin chào từ tin nhắn cũ!',
        'session_id': 'legacy-sess-1',
        'tools_used': <String>[],
        'sources': <String>[],
        'retrieval_status': 'ok',
      });
      expect(legacy.reply, 'Xin chào từ tin nhắn cũ!');
      expect(legacy.photos, isEmpty);
      expect(legacy.photoStatus, isNull);
      expect(legacy.photoPlaceId, isNull);
      expect(legacy.placeCandidates, isEmpty);
    },
  );

  testWidgets(
    'Verified POI photos: shows text & actions immediately while loading, isolates 1 broken image, opens source, and navigates to exact POI via Xem địa điểm',
    (tester) async {
      final dnMuseum = PlaceModel.fromJson(const {
        'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
        'name': 'Bảo tàng Đà Nẵng',
        'address': '31 Đường Trần Phú, Quận Hải Châu, TP. Đà Nẵng',
        'latitude': 16.076,
        'longitude': 108.223,
        'isVerified': true,
        'provenanceCount': 2,
        'category': {'name': 'museum'},
        'destination': {'name': 'Đà Nẵng'},
      });

      final pendingImg0 = Completer<Uint8List>();
      final openedUrls = <Uri>[];

      final chatRepo = _DeferredChatRepo((req) async {
        return ChatResponse.fromJson(const {
          'reply':
              'Dưới đây là **3 ảnh đã xác minh** từ dữ liệu nguồn của **Bảo tàng Đà Nẵng**:',
          'session_id': 'sess-dn-photos',
          'tools_used': ['search_poi_verified_photos'],
          'sources': ['https://www.openstreetmap.org/way/1368599361'],
          'retrieval_status': 'ok',
          'photo_status': 'ok',
          'photo_place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
          'photo_place_name': 'Bảo tàng Đà Nẵng',
          'photos': [
            {
              'image_url': 'https://example.org/pending_photo_1.png',
              'caption': 'Mặt tiền Bảo tàng Đà Nẵng',
              'artist': 'Vuong Tri Binh',
              'license': 'CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0)',
              'source_name': 'Wikimedia Commons (CC BY-SA 4.0)',
              'source_url': 'https://commons.wikimedia.org/wiki/File:Sample1.jpg',
              'place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'place_name': 'Bảo tàng Đà Nẵng',
            },
            {
              'image_url': 'https://example.org/broken_photo_2.png',
              'caption': 'Không gian trưng bày lịch sử',
              'source_name': 'Wikimedia Commons (CC0)',
              'source_url': 'https://commons.wikimedia.org/wiki/File:Sample2.jpg',
              'place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'place_name': 'Bảo tàng Đà Nẵng',
            },
            {
              'image_url': 'https://example.org/ready_photo_3.png',
              'caption': 'Hiện vật văn hóa Đà Nẵng',
              'source_name': 'Wikimedia Commons (CC BY 4.0)',
              'source_url': 'https://commons.wikimedia.org/wiki/File:Sample3.jpg',
              'place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'place_name': 'Bảo tàng Đà Nẵng',
            },
          ],
        });
      });

      final router = GoRouter(
        initialLocation: '/places/${dnMuseum.id}',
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
              _StubPlaceRepo({dnMuseum.id: dnMuseum}),
            ),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              openedUrls.add(uri);
              return true;
            }),
            wandyPhotoImageProviderBuilder.overrideWithValue((url) {
              if (url.contains('pending_photo_1')) {
                return _PendingTestImageProvider(url, pendingImg0);
              }
              if (url.contains('broken_photo_2')) {
                return _FailingTestImageProvider(url);
              }
              return MemoryImage(_k1x1Png);
            }),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Wandy from PlaceDetailScreen -> tap "Cho tôi xem ảnh ở đây"
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Bảo tàng Đà Nẵng'), findsOneWidget);

      await tester.tap(find.text('Cho tôi xem ảnh ở đây'));
      // Pump frames WITHOUT completing pendingImg0 yet!
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 1. Reply text, captions, source links, and "Xem địa điểm" buttons are IMMEDIATELY visible while photos are still loading!
      expect(find.textContaining('3 ảnh đã xác minh'), findsOneWidget);
      expect(find.text('Đang tải ảnh...'), findsWidgets);
      expect(find.text('Mặt tiền Bảo tàng Đà Nẵng'), findsOneWidget);
      expect(find.text('Tác giả: Vuong Tri Binh'), findsOneWidget);
      expect(
        find.text(
          'Giấy phép: CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0)',
        ),
        findsOneWidget,
      );
      expect(find.text('Không gian trưng bày lịch sử'), findsOneWidget);
      expect(find.text('Hiện vật văn hóa Đà Nẵng'), findsOneWidget);

      // 2. Broken image #1 shows isolated fallback without breaking card #2 or reply
      expect(find.text('Không tải được ảnh này'), findsOneWidget);
      expect(find.text('Xem địa điểm'), findsNWidgets(3));

      // Complete pending image #0 cleanly
      pendingImg0.complete(_k1x1Png);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 3. Open source link on card #0
      final sourceFinder = find.text('Nguồn: Wikimedia Commons (CC BY-SA 4.0)');
      await tester.ensureVisible(sourceFinder);
      await tester.pump();
      await tester.tap(sourceFinder);
      await tester.pump();
      expect(
        openedUrls.last.toString(),
        'https://commons.wikimedia.org/wiki/File:Sample1.jpg',
      );

      // 4. Tap "Xem địa điểm" -> navigates back to /places/cb6cce60-8270-5f43-b9f7-42de2d7d7da3
      final viewPlaceBtn = find.text('Xem địa điểm').first;
      await tester.ensureVisible(viewPlaceBtn);
      await tester.pump();
      await tester.tap(viewPlaceBtn);
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết địa điểm'), findsOneWidget);
      expect(find.text('Bảo tàng Đà Nẵng'), findsWidgets);
    },
  );

  testWidgets(
    'Empty verified photos (Chợ Hạ Long II) & Unidentified place selection & Combined photo+video cards (Bảo tàng Quảng Ninh)',
    (tester) async {
      final choHaLong2 = PlaceModel.fromJson(const {
        'id': '6215446b-2fdd-4014-aacf-23de6e45e264',
        'name': 'Chợ Hạ Long II',
        'isVerified': true,
        'provenanceCount': 1,
        'category': {'name': 'shopping'},
        'destination': {'name': 'Hạ Long'},
      });
      final btqn = PlaceModel.fromJson(const {
        'id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
        'name': 'Bảo tàng Quảng Ninh',
        'address': 'Đường Trần Quốc Nghiễn, Phường Hồng Gai, TP. Hạ Long',
        'isVerified': true,
        'provenanceCount': 2,
        'category': {'name': 'museum'},
        'destination': {'name': 'Hạ Long'},
      });

      final chatRepo = _DeferredChatRepo((req) async {
        if (req.placeId == null) {
          return ChatResponse.fromJson(const {
            'reply':
                'Bạn muốn xem ảnh của địa điểm nào? Vui lòng chọn một địa điểm trước.',
            'session_id': 'sess-pick',
            'photo_status': 'needs_place_selection',
            'place_candidates': [
              {
                'place_id': '6215446b-2fdd-4014-aacf-23de6e45e264',
                'place_name': 'Chợ Hạ Long II',
                'city': 'Hạ Long',
              },
            ],
          });
        }
        if (req.placeId == choHaLong2.id) {
          return ChatResponse.fromJson(const {
            'reply': 'GoMate chưa có ảnh đã xác minh cho địa điểm này.',
            'session_id': 'sess-empty',
            'photo_status': 'empty',
            'photo_place_id': '6215446b-2fdd-4014-aacf-23de6e45e264',
            'photo_place_name': 'Chợ Hạ Long II',
            'photos': <dynamic>[],
          });
        }
        // Combined photo + video for Bảo tàng Quảng Ninh
        return ChatResponse.fromJson(const {
          'reply': 'Dưới đây là ảnh đã xác minh và video trải nghiệm:',
          'session_id': 'sess-combined',
          'photo_status': 'ok',
          'photo_place_id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
          'photo_place_name': 'Bảo tàng Quảng Ninh',
          'photos': [
            {
              'image_url': 'https://example.org/btqn_1.png',
              'caption':
                  "Quang Ninh Museum's black glass reflective facade with colossal 3D letters for building name: 'BẢO TÀNG QUẢNG NINH'",
              'artist': 'Hoangkid',
              'license':
                  'CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0)',
              'source_name':
                  'Wikimedia Commons (CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0))',
              'source_url':
                  'https://commons.wikimedia.org/wiki/File:Quang_Ninh_Museum_facade_1.jpg',
              'place_id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
              'place_name': 'Bảo tàng Quảng Ninh',
            },
          ],
          'videos': [
            {
              'video_id': 'vid_btqn_1',
              'title': 'Khám phá Bảo tàng Quảng Ninh bên bờ vịnh Hạ Long',
              'channel_name': 'Quảng Ninh TV',
              'url': 'https://www.youtube.com/watch?v=vid_btqn_1',
              'source_mode': 'curated_fallback',
              'is_fallback': true,
              'badge_label': 'Video đã chọn',
              'open_button_label': 'Mở nguồn',
            },
          ],
        });
      });

      final router = GoRouter(
        initialLocation: '/ai',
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
              _StubPlaceRepo({choHaLong2.id: choHaLong2, btqn.id: btqn}),
            ),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            wandyPhotoImageProviderBuilder
                .overrideWithValue((_) => MemoryImage(_k1x1Png)),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Unidentified place -> ask "Cho tôi xem ảnh ở đây" -> shows candidate chip + "Chọn địa điểm"
      await tester.enterText(find.byType(TextField), 'Cho tôi xem ảnh ở đây');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Chọn địa điểm'), findsOneWidget);
      expect(find.text('Chợ Hạ Long II · Hạ Long'), findsOneWidget);

      // 2. Tap candidate chip "Chợ Hạ Long II · Hạ Long" -> triggers empty verified photos state!
      await tester.tap(find.text('Chợ Hạ Long II · Hạ Long'));
      await tester.pumpAndSettle();
      expect(find.text('Đang hỏi về: Chợ Hạ Long II'), findsOneWidget);
      expect(find.text(' · Hạ Long'), findsWidgets);
      expect(
        find.text('GoMate chưa có ảnh đã xác minh cho địa điểm này'),
        findsOneWidget,
      );
      expect(find.text('Xem địa điểm'), findsOneWidget);

      // 3. Switch to Bảo tàng Quảng Ninh and ask combined "Cho tôi xem ảnh và video ở đây"
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AiChatScreen)),
      );
      container.read(chatProvider.notifier).selectPlaceForChat(
            btqn.id,
            placeName: btqn.name,
          );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'Cho tôi xem ảnh và video ở đây',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      // Both verified photo card (with artist & license) AND experience video card render cleanly together!
      expect(find.text('Ảnh đã xác minh (1)'), findsOneWidget);
      expect(find.textContaining('Quang Ninh Museum'), findsOneWidget);
      expect(find.text('Tác giả: Hoangkid'), findsOneWidget);
      expect(
        find.text(
          'Giấy phép: CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0)',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Khám phá Bảo tàng Quảng Ninh bên bờ vịnh Hạ Long'),
        findsOneWidget,
      );
      expect(find.text('Kênh: Quảng Ninh TV'), findsOneWidget);
      expect(find.text('Mở nguồn'), findsOneWidget);
    },
  );

  test(
    'Late POI A photo response arriving AFTER switching to POI B binds strictly to message A without polluting POI B',
    () async {
      const poiAId = '9a979427-a0bb-421d-b75f-2a6ee79b120b';
      const poiBId = 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3';

      final completerA = Completer<ChatResponse>();
      final completerB = Completer<ChatResponse>();

      final chatRepo = _DeferredChatRepo((req) {
        if (req.placeId == poiAId) return completerA.future;
        return completerB.future;
      });

      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(chatRepo),
          placeRepositoryProvider.overrideWithValue(_StubPlaceRepo(const {})),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(chatProvider.notifier);

      // 1. Open POI A (Động Thiên Cung) and ask for photos (in-flight!)
      notifier.selectPlaceForChat(poiAId, placeName: 'Động Thiên Cung');
      final futureA = notifier.sendMessage('Cho tôi xem ảnh ở đây');

      // 2. Immediately switch to POI B (Bảo tàng Đà Nẵng) BEFORE A finishes, and ask for photos on B
      notifier.selectPlaceForChat(poiBId, placeName: 'Bảo tàng Đà Nẵng');
      final futureB = notifier.sendMessage('Cho tôi xem ảnh ở đây');

      // 3. POI B finishes FIRST!
      completerB.complete(
        ChatResponse.fromJson(const {
          'reply': 'Ảnh xác minh của Bảo tàng Đà Nẵng',
          'session_id': 'sess-poi-b',
          'photo_status': 'ok',
          'photo_place_id': poiBId,
          'photo_place_name': 'Bảo tàng Đà Nẵng',
          'photos': [
            {
              'image_url': 'https://example.org/poi_b.jpg',
              'caption': 'Ảnh Bảo tàng Đà Nẵng',
              'source_name': 'Wikimedia Commons',
              'source_url': 'https://commons.wikimedia.org/wiki/File:B.jpg',
              'place_id': poiBId,
              'place_name': 'Bảo tàng Đà Nẵng',
            },
          ],
        }),
      );
      await futureB;

      // 4. Now POI A's response arrives LATE!
      completerA.complete(
        ChatResponse.fromJson(const {
          'reply': 'Ảnh xác minh của Động Thiên Cung',
          'session_id': 'sess-poi-a-stale',
          'photo_status': 'ok',
          'photo_place_id': poiAId,
          'photo_place_name': 'Động Thiên Cung',
          'photos': [
            {
              'image_url': 'https://example.org/poi_a.jpg',
              'caption': 'Ảnh Động Thiên Cung',
              'source_name': 'Wikimedia Commons',
              'source_url': 'https://commons.wikimedia.org/wiki/File:A.jpg',
              'place_id': poiAId,
              'place_name': 'Động Thiên Cung',
            },
          ],
        }),
      );
      await futureA;

      final finalState = container.read(chatProvider);
      // Active context & session MUST remain POI B!
      expect(finalState.activePlaceId, poiBId);
      expect(finalState.activePlaceName, 'Bảo tàng Đà Nẵng');
      expect(finalState.sessionId, 'sess-poi-b');

      // Messages order MUST be: [user_A, assistant_A, user_B, assistant_B]!
      expect(finalState.messages.length, 4);
      expect(finalState.messages[0].isUser, isTrue);
      expect(finalState.messages[0].photoPlaceId, poiAId);

      final assistantA = finalState.messages[1];
      expect(assistantA.isAssistant, isTrue);
      expect(assistantA.photoPlaceId, poiAId);
      expect(assistantA.photos.single.placeId, poiAId);
      expect(assistantA.photos.single.caption, 'Ảnh Động Thiên Cung');

      expect(finalState.messages[2].isUser, isTrue);
      expect(finalState.messages[2].photoPlaceId, poiBId);

      final assistantB = finalState.messages[3];
      expect(assistantB.isAssistant, isTrue);
      expect(assistantB.photoPlaceId, poiBId);
      expect(assistantB.photos.single.placeId, poiBId);
      expect(assistantB.photos.single.caption, 'Ảnh Bảo tàng Đà Nẵng');
    },
  );
}
