import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_reminder_platform_service.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/on_trip_screen.dart';
import 'package:wanderai_mobile/features/trips/presentation/stop_directions_map_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/on_trip_companion_provider.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _StubChatRepo extends ChatRepository {
  final List<ChatRequest> sentRequests = [];
  int confirmCallCount = 0;

  _StubChatRepo() : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    sentRequests.add(request);
    return ChatResponse(
      reply: 'Phản hồi trực tuyến cho ${request.placeName ?? request.message}',
      sessionId: 'sess-ontrip-test',
    );
  }

  @override
  Future<Map<String, dynamic>?> confirmStopReminderProposal({
    required String tripId,
    required String itemId,
    required int leadMinutes,
    String offsetDirection = 'BEFORE_START',
    String? snapshotApprovedStartTime,
    String? snapshotApprovedEndTime,
  }) async {
    confirmCallCount++;
    return <String, dynamic>{
      'status': 'SAVED',
      'saved': true,
      'requiresReconfirm': false,
      'tripId': tripId,
      'itemId': itemId,
      'leadMinutes': leadMinutes,
    };
  }
}

class _StubTwoMuseumTripRepo extends TripRepository {
  TripModel trip;
  final List<({String tripId, String itemId, String? notes})> patchCalls = [];

  _StubTwoMuseumTripRepo(this.trip) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => trip;

  @override
  Future<List<TripModel>> getMyTrips() async => [trip];

  @override
  Future<ItineraryItemModel> updateItineraryItem(
    String tripId,
    String itemId, {
    String? activity,
    String? startTime,
    String? endTime,
    String? notes,
  }) async {
    patchCalls.add((tripId: tripId, itemId: itemId, notes: notes));
    return trip.itineraries.first.items.firstWhere((e) => e.id == itemId);
  }
}

TripModel _buildTwoMuseumTrip() {
  return TripModel.fromJson({
    'id': 'trip-two-museums-0912',
    'userId': 'user-qa-a',
    'title': 'Hành trình 2 Bảo tàng Đà Nẵng',
    'startDate': '2026-12-09T00:00:00.000Z',
    'endDate': '2026-12-09T00:00:00.000Z',
    'totalBudget': 300000,
    'currency': 'VND',
    'status': 'PLANNED',
    'itineraries': [
      {
        'id': 'day-1',
        'tripId': 'trip-two-museums-0912',
        'dayNumber': 1,
        'date': '2026-12-09T00:00:00.000Z',
        'title': 'Ngày 1',
        'items': [
          {
            'id': 'item-museum-danang',
            'itineraryId': 'day-1',
            'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            'orderIndex': 1,
            'startTime': '08:30',
            'endTime': '10:00',
            'activity': 'Tham quan Bảo tàng Đà Nẵng',
            'estimatedCost': 20000,
            'costStatus': 'VERIFIED',
            'place': {
              'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'name': 'Bảo tàng Đà Nẵng',
              'address': '42 Đường Trần Phú, Hải Châu, Đà Nẵng',
              'latitude': 16.0748319,
              'longitude': 108.2239805,
            },
          },
          {
            'id': 'item-museum-cham',
            'itineraryId': 'day-1',
            'placeId': 'd8f1c110-1234-4a5b-8901-cham00000002',
            'orderIndex': 2,
            'startTime': '14:00',
            'endTime': '16:00',
            'activity': 'Tham quan Bảo tàng Điêu khắc Chăm',
            'estimatedCost': 60000,
            'costStatus': 'VERIFIED',
            'place': {
              'id': 'd8f1c110-1234-4a5b-8901-cham00000002',
              'name': 'Bảo tàng Điêu khắc Chăm',
              'address': '02 Đường 2 Tháng 9, Hải Châu, Đà Nẵng',
              'latitude': 16.060417,
              'longitude': 108.223379,
            },
          },
        ],
      },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Wandy <-> On-Trip (Mục 2 & Mục 3)', () {
    testWidgets(
      'Mục 2: Handoff tripId & itemId from OnTripScreen -> Wandy Reminder Proposal Card shows stop, date, time, content, confirm button; double-tapping confirm schedules ONLY ONE reminder',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues({});
        final trip = _buildTwoMuseumTrip();
        final tripRepo = _StubTwoMuseumTripRepo(trip);
        final reminderSvc = InMemoryTripReminderPlatformService();

        final router = GoRouter(
          initialLocation:
              '/trips/${trip.id}/on-trip?itemId=item-museum-danang',
          routes: [
            GoRoute(
              path: '/trips/:id/on-trip',
              builder: (context, state) => OnTripScreen(
                tripId: state.pathParameters['id']!,
                initialItemId: state.uri.queryParameters['itemId'],
              ),
            ),
            GoRoute(
              path: '/wandy-chat',
              builder: (context, state) => AiChatScreen(
                initialTripId: state.uri.queryParameters['tripId'],
                initialItemId: state.uri.queryParameters['itemId'],
              ),
            ),
          ],
        );

        final chatRepo = _StubChatRepo();
        final container = ProviderContainer(
          overrides: [
            currentTripViewerIdProvider.overrideWithValue('user-qa-a'),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
          ],
        );
        addTearDown(() {
          container.dispose();
          reminderSvc.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap "Hỏi Wandy" on OnTripScreen -> passes tripId & itemId to Wandy
        final askWandyBtn = find.byKey(const Key('on_trip_ask_wandy_button'));
        await tester.ensureVisible(askWandyBtn);
        await tester.pumpAndSettle();
        await tester.tap(askWandyBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('wandy_ontrip_context_banner')),
          findsOneWidget,
        );
        expect(
          container.read(chatProvider).activeOnTripContext?.tripId,
          'trip-two-museums-0912',
        );
        expect(
          container.read(chatProvider).activeOnTripContext?.itemId,
          'item-museum-danang',
        );

        // Send natural reminder request
        await container.read(chatProvider.notifier).sendMessage(
              'Nhắc mình trước 15 phút nhớ mang thẻ sinh viên bản cứng',
            );
        await tester.pumpAndSettle();

        final assistantMsg = container
            .read(chatProvider)
            .visibleMessages
            .lastWhere((m) => m.isAssistant);
        expect(
          find.byKey(Key('wandy_ontrip_reminder_card_${assistantMsg.id}')),
          findsOneWidget,
        );

        // Card displays: stop name, date, time (08:30 - 15m = 08:15), content, confirm button
        expect(find.textContaining('Bảo tàng Đà Nẵng'), findsWidgets);
        expect(find.textContaining('09/12/2026'), findsWidgets);
        expect(find.textContaining('08:15'), findsWidgets);
        expect(
          find.textContaining('Nhớ mang thẻ sinh viên bản cứng'),
          findsWidgets,
        );

        final confirmBtn = find.byKey(
          Key('wandy_ontrip_confirm_reminder_button_${assistantMsg.id}'),
        );
        await tester.ensureVisible(confirmBtn);
        await tester.pumpAndSettle();

        // Double-tap confirm synchronously back-to-back -> creates ONLY ONE reminder!
        await tester.tap(confirmBtn);
        await tester.tap(confirmBtn, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(chatRepo.sentRequests.length, 1);
        expect(chatRepo.sentRequests.single.tripId, 'trip-two-museums-0912');
        expect(chatRepo.sentRequests.single.itemId, 'item-museum-danang');
        expect(chatRepo.confirmCallCount, 1);
        expect(reminderSvc.scheduleCallCount, 1);
        expect(reminderSvc.scheduledByNotificationId.length, 1);
        expect(
          find.byKey(
            Key('wandy_ontrip_reminder_confirmed_badge_${assistantMsg.id}'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Mục 3: Editable Note Proposal before saving & Two-Museum Disambiguation -> Directions opens StopDirectionsMapScreen for exact chosen placeId',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues({});
        final trip = _buildTwoMuseumTrip();
        final tripRepo = _StubTwoMuseumTripRepo(trip);
        final reminderSvc = InMemoryTripReminderPlatformService();

        final router = GoRouter(
          initialLocation:
              '/wandy-chat?tripId=${trip.id}&itemId=item-museum-danang',
          routes: [
            GoRoute(
              path: '/wandy-chat',
              builder: (context, state) => AiChatScreen(
                initialTripId: state.uri.queryParameters['tripId'],
                initialItemId: state.uri.queryParameters['itemId'],
              ),
            ),
            GoRoute(
              path: '/trips/:id/on-trip/map',
              builder: (context, state) => StopDirectionsMapScreen(
                args: state.extra as StopDirectionsMapArgs,
              ),
            ),
          ],
        );

        final chatRepo = _StubChatRepo();
        final container = ProviderContainer(
          overrides: [
            currentTripViewerIdProvider.overrideWithValue('user-qa-a'),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
          ],
        );
        addTearDown(() {
          container.dispose();
          reminderSvc.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Note proposal -> customer views and edits text before saving
        await container.read(chatProvider.notifier).sendMessage(
              'Ghi chú cho chặng này: gửi xe cổng Trần Phú',
            );
        await tester.pumpAndSettle();

        final noteMsg = container
            .read(chatProvider)
            .visibleMessages
            .lastWhere((m) => m.isAssistant);
        final noteInput =
            find.byKey(Key('wandy_ontrip_note_input_${noteMsg.id}'));
        expect(noteInput, findsOneWidget);

        // Customer edits note before saving
        await tester.ensureVisible(noteInput);
        await tester.enterText(
          noteInput,
          'Gửi xe cổng 42 Bạch Đằng, mang thẻ sinh viên',
        );
        await tester.pumpAndSettle();

        final saveNoteBtn =
            find.byKey(Key('wandy_ontrip_save_note_button_${noteMsg.id}'));
        await tester.ensureVisible(saveNoteBtn);
        await tester.tap(saveNoteBtn);
        await tester.pumpAndSettle();

        final savedLocalNote = container
            .read(onTripCompanionProvider)
            .stopState(trip.id, 'item-museum-danang')
            ?.customNote;
        expect(savedLocalNote, 'Gửi xe cổng 42 Bạch Đằng, mang thẻ sinh viên');
        expect(tripRepo.patchCalls.length, 1);
        expect(
          tripRepo.patchCalls.single.notes,
          'Gửi xe cổng 42 Bạch Đằng, mang thẻ sinh viên',
        );

        // 2. Two museums in trip & ambiguous prompt "Chỉ đường đến bảo tàng" -> shows BOTH museum names!
        await container.read(chatProvider.notifier).sendMessage(
              'Chỉ đường đến bảo tàng',
            );
        await tester.pumpAndSettle();

        final disambigMsg = container
            .read(chatProvider)
            .visibleMessages
            .lastWhere((m) => m.isAssistant);
        expect(
          find.byKey(Key('wandy_ontrip_disambiguation_card_${disambigMsg.id}')),
          findsOneWidget,
        );
        final pick0 =
            find.byKey(Key('wandy_ontrip_pick_stop_${disambigMsg.id}_0'));
        final pick1 =
            find.byKey(Key('wandy_ontrip_pick_stop_${disambigMsg.id}_1'));
        expect(pick0, findsOneWidget);
        expect(pick1, findsOneWidget);
        expect(find.text('Bảo tàng Đà Nẵng'), findsWidgets);
        expect(find.text('Bảo tàng Điêu khắc Chăm'), findsWidgets);

        // Customer picks the second museum ("Bảo tàng Điêu khắc Chăm")
        await tester.ensureVisible(pick1);
        await tester.tap(pick1);
        await tester.pumpAndSettle();

        final dirMsg = container
            .read(chatProvider)
            .visibleMessages
            .lastWhere((m) => m.isAssistant);
        final openMapBtn =
            find.byKey(Key('wandy_ontrip_open_map_button_${dirMsg.id}'));
        expect(openMapBtn, findsOneWidget);

        // Tap reused directions button -> opens StopDirectionsMapScreen for exact placeId of Bảo tàng Điêu khắc Chăm!
        await tester.ensureVisible(openMapBtn);
        await tester.tap(openMapBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(
            const Key(
              'stop_map_target_marker_d8f1c110-1234-4a5b-8901-cham00000002',
            ),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Bảo tàng Điêu khắc Chăm'), findsWidgets);
      },
    );
  });
}
