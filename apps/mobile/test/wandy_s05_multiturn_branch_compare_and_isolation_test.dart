import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/session/session_reset.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/widgets/verified_place_photo_box.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

const _hcmDaNangId = 'c573cb9b-3ec8-5b59-9d5c-8b3737add5e7';
const _hcmHueId = '049090ca-2127-53be-ad93-8f8e60e9ac34';
const _hcmHaNoiId = '89982921-9495-52a1-a2a1-204961327524';
const _lsqgTranQuangKhaiId = '015e7408-de4d-5df7-88ef-cd266dc10277';
const _lsqgTrangTienId = '06d8683d-46d2-5f86-bf8d-4dc72dba37ec';
const _btqnHaLongId = '7f6d9e01-2222-4444-8888-abcdef123456';

final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeUrlLauncher extends UrlLauncherPlatform {
  final List<String> launchedUrls = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrls.add(url);
    return true;
  }
}

class _NoopLocationService extends LocationService {
  @override
  Future<LocationPermissionState> checkPermission() async =>
      LocationPermissionState.denied;

  @override
  Future<LocationPermissionState> requestPermission() async =>
      LocationPermissionState.denied;

  @override
  Future<bool> isServiceEnabled() async => false;

  @override
  Future<LocationFix> currentFix() =>
      Future<LocationFix>.error(StateError('GPS disabled in test'));
}

class _S05BackendAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> chatRequests = <Map<String, dynamic>>[];
  final List<String> deletedSessions = <String>[];
  Completer<Map<String, dynamic>>? holdNextDaNangChat;
  bool failNextChatOffline = false;
  int simulatedServerDelayMs = 0;

  static final Map<String, Map<String, dynamic>> _placesById = {
    _hcmDaNangId: {
      'id': _hcmDaNangId,
      'name': 'Bảo tàng Hồ Chí Minh',
      'slug': 'bao-tang-ho-chi-minh-da-nang',
      'description': 'Chi nhánh Quân khu 5 tại Đà Nẵng.',
      'address': null,
      'latitude': 16.0464824,
      'longitude': 108.2182471,
      'isVerified': true,
      'destination_name': 'Đà Nẵng',
      'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': ['https://upload.wikimedia.org/commons/hcm-dn.jpg'],
      'source': {
        'name': 'OpenStreetMap',
        'canonicalUrl': 'https://www.openstreetmap.org/way/303341669',
      },
    },
    _hcmHueId: {
      'id': _hcmHueId,
      'name': 'Bảo tàng Hồ Chí Minh',
      'slug': 'bao-tang-ho-chi-minh-hue',
      'description': 'Bảo tàng Hồ Chí Minh Thừa Thiên Huế.',
      'address': '7 Lê Lợi, Huế',
      'latitude': 16.459625,
      'longitude': 107.581108,
      'isVerified': true,
      'destination_name': 'Huế',
      'destination': {'id': 'dest-hue', 'name': 'Huế'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': <String>[],
      'source': {
        'name': 'OpenStreetMap',
        'canonicalUrl': 'https://www.openstreetmap.org/way/240266284',
      },
    },
    _hcmHaNoiId: {
      'id': _hcmHaNoiId,
      'name': 'Bảo tàng Hồ Chí Minh',
      'slug': 'bao-tang-ho-chi-minh-ha-noi',
      'description': 'Bảo tàng Hồ Chí Minh tại Ba Đình, Hà Nội.',
      'address': '19 Phố Ngọc Hà, Phường Ba Đình, Hà Nội',
      'latitude': 21.035618,
      'longitude': 105.832625,
      'isVerified': true,
      'destination_name': 'Hà Nội',
      'destination': {'id': 'dest-hn', 'name': 'Hà Nội'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': <String>[],
      'source': {
        'name': 'OpenStreetMap',
        'canonicalUrl': 'https://www.openstreetmap.org/way/999001',
      },
    },
    _lsqgTranQuangKhaiId: {
      'id': _lsqgTranQuangKhaiId,
      'name': 'Bảo tàng Lịch sử Quốc gia Việt Nam',
      'slug': 'bt-lsqg-tran-quang-khai',
      'description': 'Cơ sở 216 Trần Quang Khải.',
      'address': '216 Đường Trần Quang Khải, Hoàn Kiếm, Hà Nội',
      'latitude': 21.025331,
      'longitude': 105.858617,
      'isVerified': true,
      'destination_name': 'Hà Nội',
      'destination': {'id': 'dest-hn', 'name': 'Hà Nội'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': <String>[],
      'source': {
        'name': 'OpenStreetMap',
        'canonicalUrl': 'https://www.openstreetmap.org/way/555216',
      },
    },
    _lsqgTrangTienId: {
      'id': _lsqgTrangTienId,
      'name': 'Bảo tàng Lịch sử Quốc gia Việt Nam',
      'slug': 'bt-lsqg-trang-tien',
      'description': 'Cơ sở 1 Tràng Tiền.',
      'address': '1 Phố Tràng Tiền, Hoàn Kiếm, Hà Nội',
      'latitude': 21.024243,
      'longitude': 105.859716,
      'isVerified': true,
      'destination_name': 'Hà Nội',
      'destination': {'id': 'dest-hn', 'name': 'Hà Nội'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': <String>[],
      'source': {
        'name': 'OpenStreetMap',
        'canonicalUrl': 'https://www.openstreetmap.org/way/555001',
      },
    },
    _btqnHaLongId: {
      'id': _btqnHaLongId,
      'name': 'Bảo tàng Quảng Ninh',
      'slug': 'bao-tang-quang-ninh',
      'description': 'Bảo tàng bên bờ vịnh Hạ Long.',
      'address': 'Trần Quốc Nghiễn, Hồng Gai, Hạ Long',
      'latitude': 20.9515,
      'longitude': 107.0812,
      'isVerified': true,
      'destination_name': 'Hạ Long',
      'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
      'category': {'id': 'cat-museum', 'name': 'museum'},
      'images': ['https://upload.wikimedia.org/commons/btqn.jpg'],
      'source': {
        'name': 'Bảo tàng – Thư viện Quảng Ninh',
        'canonicalUrl': 'https://baotangthuvienquangninh.vn/gia-ve',
      },
    },
  };

  @override
  void close({bool force = false}) {}

  ResponseBody _json(int status, Map<String, dynamic> payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final method = options.method.toUpperCase();

    if (method == 'GET' && path == '/places') {
      final q = (options.queryParameters['search']?.toString() ?? '')
          .trim()
          .toLowerCase();
      final items = _placesById.values.where((p) {
        if (q.isEmpty) return true;
        return (p['name'] as String).toLowerCase().contains(q);
      }).toList();
      return _json(200, {
        'success': true,
        'data': {'items': items, 'total': items.length},
      });
    }

    if (method == 'GET' && path.startsWith('/places/')) {
      final rest = path.substring('/places/'.length);
      if (rest.endsWith('/reviews')) {
        return _json(200, {'success': true, 'data': <dynamic>[]});
      }
      final found = _placesById[rest];
      if (found != null) {
        return _json(200, {'success': true, 'data': found});
      }
    }

    if (method == 'GET' && path.contains('youtube')) {
      return _json(200, {'success': true, 'data': <dynamic>[]});
    }

    if (method == 'DELETE' && path.startsWith('/ai/chat/')) {
      final sid = Uri.decodeComponent(path.substring('/ai/chat/'.length));
      deletedSessions.add(sid);
      return _json(200, {'success': true, 'data': {'cleared': true}});
    }

    if (method == 'POST' && path == '/ai/chat') {
      Map<String, dynamic> body = <String, dynamic>{};
      if (options.data is Map) {
        body = Map<String, dynamic>.from(options.data as Map);
      } else if (requestStream != null) {
        final rawText = await utf8.decoder.bind(requestStream).join();
        if (rawText.isNotEmpty) {
          body = Map<String, dynamic>.from(
            jsonDecode(rawText) as Map<dynamic, dynamic>,
          );
        }
      }
      chatRequests.add(body);

      if (failNextChatOffline) {
        failNextChatOffline = false;
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'Failed host lookup',
        );
      }

      if (simulatedServerDelayMs > 0) {
        await Future<void>.delayed(
          Duration(milliseconds: simulatedServerDelayMs),
        );
      }

      final msg = (body['message'] as String? ?? '').trim();
      final lowerMsg = msg.toLowerCase();
      final sid = (body['session_id'] as String?) ?? 'sess-s05-museum';
      final pid = body['place_id'] as String?;

      if (pid == _hcmDaNangId && holdNextDaNangChat != null) {
        final held = await holdNextDaNangChat!.future;
        return _json(201, {'success': true, 'data': held});
      }

      // Comparison turn ("So sánh hai nơi") on preserved session
      if (lowerMsg.contains('so sánh') || lowerMsg.contains('so sanh')) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Dưới đây là bảng đối chiếu riêng từng cơ sở dựa trên dữ liệu đã xác minh của GoMate:\n\n'
                '1. **Bảo tàng Hồ Chí Minh (Đà Nẵng)**\n'
                '   * **Địa chỉ:** Chưa có thông tin địa chỉ số nhà/tên đường đã xác minh trong dữ liệu hiện có.\n'
                '   * **Giờ mở cửa:** **Chưa có nguồn xác minh giờ mở cửa** trong dữ liệu hiện có.\n'
                '   * **Giá vé / Chi phí:** **Chưa có thông tin giá vé đã xác minh** (giữ trạng thái chưa xác minh, không tự gán 0đ).\n'
                '   * **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/303341669)\n\n'
                '2. **Bảo tàng Hồ Chí Minh (Huế)**\n'
                '   * **Địa chỉ:** 7 Lê Lợi, Huế\n'
                '   * **Giờ mở cửa:** **Mo-Su 08:00-11:00, 14:00-16:45**\n'
                '   * **Giá vé / Chi phí:** **Chưa có thông tin giá vé đã xác minh** (giữ trạng thái chưa xác minh, không tự gán 0đ).\n'
                '   * **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/240266284)',
            'session_id': sid,
            'retrieval_status': 'ok',
            'sources': [
              'https://www.openstreetmap.org/way/303341669',
              'https://www.openstreetmap.org/way/240266284',
            ],
            'answer_mode': 'poi_verified_data',
            'timing_ms': {
              'trace_id': 'tr-compare',
              'retrieval_ms': 142.0,
              'llm_wait_ms': 0.0,
              'retry_count': 0,
              'retry_wait_ms': 0.0,
              'total_ms': 145.0,
              'entity_trace': {
                'app_place_id': pid,
                'confirmed_place_id': '$_hcmDaNangId,$_hcmHueId',
                'confirmed_place_name':
                    'Bảo tàng Hồ Chí Minh vs Bảo tàng Hồ Chí Minh',
                'confirmed_city': 'Đà Nẵng vs Huế',
                'search_returned_places': [
                  {
                    'place_id': _hcmDaNangId,
                    'place_name': 'Bảo tàng Hồ Chí Minh',
                    'city': 'Đà Nẵng',
                  },
                  {
                    'place_id': _hcmHueId,
                    'place_name': 'Bảo tàng Hồ Chí Minh',
                    'city': 'Huế',
                  },
                ],
                'sources_fed_to_model': [
                  'https://www.openstreetmap.org/way/303341669',
                  'https://www.openstreetmap.org/way/240266284',
                ],
              },
            },
          },
        });
      }

      // Sibling switch to Huế ("Còn Huế?", "Còn Huế thì sao?", "còn Hue thì sao") or pinned Huế turn
      if (pid == _hcmHueId ||
          (pid == _hcmDaNangId &&
              (lowerMsg.contains('huế') || lowerMsg.contains('hue')))) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Dưới đây là thông tin đã xác minh từ kho dữ liệu GoMate cho **Bảo tàng Hồ Chí Minh** (Huế):\n\n'
                '1. **Giờ mở cửa:** **Mo-Su 08:00-11:00, 14:00-16:45** *(theo OpenStreetMap: https://www.openstreetmap.org/way/240266284)*.\n\n'
                '2. **Bảng giá / Chi phí:** Hiện **đang thiếu thông tin bảng giá hoặc giá vé đã xác minh** trong dữ liệu hiện có.\n\n'
                '3. **Địa chỉ đã xác minh:** **7 Lê Lợi, Huế**.\n\n'
                '* **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/240266284) — Ngày kiểm tra/cập nhật: **02/12/2026**.',
            'session_id': sid,
            'retrieval_status': 'ok',
            'sources': ['https://www.openstreetmap.org/way/240266284'],
            'answer_mode': 'poi_verified_data',
            'timing_ms': {
              'trace_id': 'tr-hue',
              'retrieval_ms': 138.5,
              'llm_wait_ms': 0.0,
              'retry_count': 0,
              'retry_wait_ms': 0.0,
              'total_ms': 140.1,
              'entity_trace': {
                'app_place_id': pid,
                'confirmed_place_id': _hcmHueId,
                'confirmed_place_name': 'Bảo tàng Hồ Chí Minh',
                'confirmed_city': 'Huế',
                'search_returned_places': [
                  {
                    'place_id': _hcmHueId,
                    'place_name': 'Bảo tàng Hồ Chí Minh',
                    'city': 'Huế',
                  },
                ],
                'sources_fed_to_model': [
                  'https://www.openstreetmap.org/way/240266284',
                ],
              },
            },
          },
        });
      }

      // Turn 1 on Đà Nẵng
      if (pid == _hcmDaNangId) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Mình chưa có nguồn xác minh giờ mở cửa của Bảo tàng Hồ Chí Minh tại Đà Nẵng.\n\n'
                'Thông tin thực tế hiện có trong kho dữ liệu GoMate cho **Bảo tàng Hồ Chí Minh** (Đà Nẵng):\n\n'
                '1. **Giờ mở cửa:** Hiện **đang thiếu thông tin giờ mở cửa đã xác minh**.\n\n'
                '2. **Địa chỉ chi tiết:** Hiện **chưa có địa chỉ số nhà/tên đường cụ thể đã xác minh** (đã xác minh tọa độ `16.0464824, 108.2182471` tại **Đà Nẵng**).\n\n'
                '* **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/303341669) — Ngày kiểm tra/cập nhật: **02/12/2026**.',
            'session_id': sid,
            'retrieval_status': 'ok',
            'sources': ['https://www.openstreetmap.org/way/303341669'],
            'answer_mode': 'poi_verified_data',
            'timing_ms': {
              'trace_id': 'tr-dn',
              'retrieval_ms': 145.0,
              'llm_wait_ms': 0.0,
              'retry_count': 0,
              'retry_wait_ms': 0.0,
              'total_ms': 147.0,
              'entity_trace': {
                'app_place_id': pid,
                'confirmed_place_id': _hcmDaNangId,
                'confirmed_place_name': 'Bảo tàng Hồ Chí Minh',
                'confirmed_city': 'Đà Nẵng',
                'search_returned_places': [
                  {
                    'place_id': _hcmDaNangId,
                    'place_name': 'Bảo tàng Hồ Chí Minh',
                    'city': 'Đà Nẵng',
                  },
                ],
                'sources_fed_to_model': [
                  'https://www.openstreetmap.org/way/303341669',
                ],
              },
            },
          },
        });
      }

      // Multi-facility disambiguation ("Bảo tàng Lịch sử Quốc gia Việt Nam mở cửa mấy giờ?")
      if (pid == null && lowerMsg.contains('lịch sử quốc gia')) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Tại **Hà Nội**, hiện có **2 cơ sở cùng tên Bảo tàng Lịch sử Quốc gia Việt Nam** trong dữ liệu GoMate:\n'
                '1. **Bảo tàng Lịch sử Quốc gia Việt Nam (Hà Nội)** — Địa chỉ: **216 Đường Trần Quang Khải, Hoàn Kiếm, Hà Nội**\n'
                '2. **Bảo tàng Lịch sử Quốc gia Việt Nam (Hà Nội)** — Địa chỉ: **1 Phố Tràng Tiền, Hoàn Kiếm, Hà Nội**\n\n'
                'Bạn đang muốn xem thông tin của **216 Đường Trần Quang Khải** hay **1 Phố Tràng Tiền**?',
            'session_id': 'sess-lsqg-disambig',
            'retrieval_status': 'empty',
            'sources': <String>[],
            'answer_mode': 'place_disambiguation',
            'place_candidates': [
              {
                'place_id': _lsqgTranQuangKhaiId,
                'place_name': 'Bảo tàng Lịch sử Quốc gia Việt Nam',
                'city': 'Hà Nội',
              },
              {
                'place_id': _lsqgTrangTienId,
                'place_name': 'Bảo tàng Lịch sử Quốc gia Việt Nam',
                'city': 'Hà Nội',
              },
            ],
            'timing_ms': {
              'trace_id': 'tr-disambig',
              'retrieval_ms': 42.0,
              'llm_wait_ms': 0.0,
              'retry_count': 0,
              'retry_wait_ms': 0.0,
              'total_ms': 43.0,
            },
          },
        });
      }

      if (pid == _lsqgTrangTienId) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                '* **Giờ mở cửa:** **08:00-12:00, 13:30-17:00**\n'
                '* **Địa chỉ:** 1 Phố Tràng Tiền, Hoàn Kiếm, Hà Nội\n'
                '* **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/555001) — Ngày kiểm tra/cập nhật: **02/12/2026**.',
            'session_id': sid,
            'retrieval_status': 'ok',
            'sources': ['https://www.openstreetmap.org/way/555001'],
            'answer_mode': 'poi_verified_data',
            'timing_ms': {
              'trace_id': 'tr-trang-tien',
              'retrieval_ms': 95.0,
              'llm_wait_ms': 0.0,
              'total_ms': 97.0,
              'entity_trace': {
                'app_place_id': _lsqgTrangTienId,
                'confirmed_place_id': _lsqgTrangTienId,
                'confirmed_place_name': 'Bảo tàng Lịch sử Quốc gia Việt Nam',
                'confirmed_city': 'Hà Nội',
              },
            },
          },
        });
      }

      if (pid == _btqnHaLongId) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                '* **Giờ mở cửa:** **08:00 - 17:00** *(Nguồn: [Bảo tàng – Thư viện Quảng Ninh](https://baotangthuvienquangninh.vn/gia-ve) · Ngày kiểm: 27/11/2026)*',
            'session_id': 'sess-btqn',
            'retrieval_status': 'ok',
            'sources': ['https://baotangthuvienquangninh.vn/gia-ve'],
            'answer_mode': 'poi_verified_data',
          },
        });
      }

      return _json(201, {
        'success': true,
        'data': {
          'reply': 'Đã xử lý câu hỏi.',
          'session_id': sid,
          'retrieval_status': 'ok',
          'sources': <String>[],
        },
      });
    }

    return _json(200, {'success': true, 'data': <String, dynamic>{}});
  }
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void main() {
  testWidgets(
    'S05 3-turn regression: Đà Nẵng -> "Còn Huế thì sao?" & "còn Hue thì sao" & "ở đây" -> "So sánh hai nơi" preserves session, distinguishes both sources, and Chỉ đường opens Huế (7 Lê Lợi)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final fakeLauncher = _FakeUrlLauncher();
      UrlLauncherPlatform.instance = fakeLauncher;
      final launchedUris = <Uri>[];

      final backend = _S05BackendAdapter();
      final router = GoRouter(
        initialLocation: '/places/$_hcmDaNangId',
        routes: [
          GoRoute(
            path: '/places/:id',
            builder: (_, state) =>
                PlaceDetailScreen(placeId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/wandy-chat',
            builder: (_, __) => const AiChatScreen(),
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          placeDetailPollIntervalProvider.overrideWithValue(null),
          placePhotoProviderBuilderProvider.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          externalUriOpenerProvider.overrideWithValue((uri) async {
            launchedUris.add(uri);
            return true;
          }),
          externalUriCapabilityProvider.overrideWithValue((_) async => true),
          locationServiceProvider.overrideWithValue(_NoopLocationService()),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester, 10);

      // Open Wandy from Bảo tàng Hồ Chí Minh (Đà Nẵng) PlaceDetail
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await _pumpFrames(tester, 8);
      expect(
        container.read(chatProvider).activePlaceDisplayLabel,
        'Bảo tàng Hồ Chí Minh · Đà Nẵng',
      );

      // Turn 1: Ask about Đà Nẵng ("ở đây")
      await tester.tap(find.byKey(const Key('ai_chat_clear_input_button')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Ở đây mở cửa mấy giờ?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      expect(backend.chatRequests[0]['place_id'], _hcmDaNangId);
      expect(backend.chatRequests[0]['session_id'], isNull);
      expect(container.read(chatProvider).sessionId, 'sess-s05-museum');
      expect(find.textContaining('OpenStreetMap · Đà Nẵng'), findsOneWidget);

      // Turn 2: Ask "Còn Huế thì sao?" WITHOUT re-typing "Bảo tàng Hồ Chí Minh"
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Còn Huế thì sao?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      // CRITICAL STEP 1 & STEP 2 ASSERTIONS: session_id is PRESERVED & Huế branch resolved!
      expect(backend.chatRequests[1]['session_id'], 'sess-s05-museum');
      expect(container.read(chatProvider).activePlaceId, _hcmHueId);
      expect(
        container.read(chatProvider).activePlaceDisplayLabel,
        'Bảo tàng Hồ Chí Minh · Huế',
      );
      expect(find.textContaining('7 Lê Lợi, Huế'), findsOneWidget);
      expect(
        find.textContaining('Mo-Su 08:00-11:00, 14:00-16:45'),
        findsOneWidget,
      );
      expect(find.textContaining('OpenStreetMap · Huế'), findsOneWidget);

      // Verify deictic "ở đây" after switching to Huế stays locked on Huế (`_hcmHueId`)!
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Ở đây giá vé thế nào?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);
      expect(backend.chatRequests[2]['session_id'], 'sess-s05-museum');
      expect(backend.chatRequests[2]['place_id'], _hcmHueId);

      // Also verify unaccented "còn Hue thì sao" pattern works cleanly
      container.read(chatProvider.notifier).selectPlaceForChat(
            _hcmDaNangId,
            placeName: 'Bảo tàng Hồ Chí Minh',
            placeCity: 'Đà Nẵng',
          );
      await _pumpFrames(tester, 4);
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'còn Hue thì sao',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);
      expect(container.read(chatProvider).activePlaceId, _hcmHueId);
      expect(
        container.read(chatProvider).activePlaceDisplayLabel,
        'Bảo tàng Hồ Chí Minh · Huế',
      );

      // Turn 3: Ask "So sánh hai nơi"
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'So sánh hai nơi',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      final compareReq = backend.chatRequests.last;
      expect(compareReq['session_id'], 'sess-s05-museum');
      expect(compareReq['message'], 'So sánh hai nơi');

      // Verify comparison reply keeps Place 1 (Đà Nẵng) and Place 2 (Huế) side-by-side AND distinguishes both source chips!
      expect(
        find.textContaining('Bảo tàng Hồ Chí Minh (Đà Nẵng)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Bảo tàng Hồ Chí Minh (Huế)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('OpenStreetMap · Đà Nẵng (way/303341669)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('OpenStreetMap · Huế (way/240266284)'),
        findsWidgets,
      );

      // S05 Closure Gate #4: Tapping "Chỉ đường" on Huế branch opens Huế destination (`16.459625, 107.581108`) — NOT Đà Nẵng!
      await tester.tap(
        find.byKey(const Key('ai_chat_active_place_directions')),
      );
      await _pumpFrames(tester, 8);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('directions_destination_coords')))
            .data,
        contains('16.45962, 107.58111'),
      );
      await tester.tap(
        find.byKey(const Key('directions_sheet_launch_button')),
      );
      await _pumpFrames(tester, 6);

      expect(launchedUris, isNotEmpty);
      final launchedStr = launchedUris.last.toString();
      expect(launchedStr, contains('16.459625'));
      expect(launchedStr, contains('107.581108'));
      expect(launchedStr, isNot(contains('16.0464824')));
    },
  );

  testWidgets(
    'S05 multi-facility disambiguation with street addresses: user selects 1 Phố Tràng Tiền -> header, banner, content, source card, and Chỉ đường ALL point to single placeId',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final launchedUris = <Uri>[];
      final backend = _S05BackendAdapter();

      final container = ProviderContainer(
        overrides: [
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          externalUriOpenerProvider.overrideWithValue((uri) async {
            launchedUris.add(uri);
            return true;
          }),
          externalUriCapabilityProvider.overrideWithValue((_) async => true),
          locationServiceProvider.overrideWithValue(_NoopLocationService()),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const AiChatScreen(),
          ),
        ),
      );
      await _pumpFrames(tester, 6);

      // Ask about ambiguous museum with 2 facilities in Hà Nội
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Bảo tàng Lịch sử Quốc gia Việt Nam mở cửa mấy giờ?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      final disambigMsg = container
          .read(chatProvider)
          .visibleMessages
          .lastWhere((m) => m.isAssistant);

      // Both options display their exact street addresses!
      expect(
        find.byKey(Key('wandy_disambig_candidate_${disambigMsg.id}_0')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('wandy_disambig_candidate_${disambigMsg.id}_1')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Địa chỉ: 216 Đường Trần Quang Khải, Hoàn Kiếm, Hà Nội',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Địa chỉ: 1 Phố Tràng Tiền, Hoàn Kiếm, Hà Nội'),
        findsOneWidget,
      );

      // Customer selects facility #2 (1 Phố Tràng Tiền)
      await tester.ensureVisible(
        find.byKey(Key('wandy_disambig_candidate_${disambigMsg.id}_1')),
      );
      await tester.tap(
        find.byKey(Key('wandy_disambig_candidate_${disambigMsg.id}_1')),
      );
      await _pumpFrames(tester, 8);

      final stateAfterPick = container.read(chatProvider);
      expect(stateAfterPick.activePlaceId, _lsqgTrangTienId);
      expect(stateAfterPick.sessionId, 'sess-lsqg-disambig');
      expect(backend.chatRequests.last['place_id'], _lsqgTrangTienId);
      expect(backend.chatRequests.last['session_id'], 'sess-lsqg-disambig');

      // Header, banner, content, source card, and Chỉ đường ALL point to _lsqgTrangTienId!
      expect(
        find.textContaining('Bảo tàng Lịch sử Quốc gia Việt Nam (1 Phố Tràng Tiền)'),
        findsWidgets,
      );
      expect(find.textContaining('08:00-12:00, 13:30-17:00'), findsOneWidget);
      expect(
        find.textContaining('OpenStreetMap · Hà Nội (way/555001)'),
        findsOneWidget,
      );

      final resolvedAssistant = stateAfterPick.visibleMessages.last;
      await tester.ensureVisible(
        find.byKey(Key('wandy_message_directions_${resolvedAssistant.id}')),
      );
      await tester.tap(
        find.byKey(Key('wandy_message_directions_${resolvedAssistant.id}')),
      );
      await _pumpFrames(tester, 8);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('directions_destination_coords')))
            .data,
        contains('21.02424, 105.85972'),
      );
      await tester.tap(
        find.byKey(const Key('directions_sheet_launch_button')),
      );
      await _pumpFrames(tester, 6);

      expect(launchedUris, isNotEmpty);
      expect(launchedUris.last.toString(), contains('21.024243'));
      expect(launchedUris.last.toString(), contains('105.859716'));
    },
  );

  testWidgets(
    'S05 Step 4, 5 & 6: Switch A->B while A pending + close keyboard/switch screen/return; Cuộc trò chuyện mới; Logout A -> Login B; double-tap Thử lại & 3-milestone timing separation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = _S05BackendAdapter()
        ..holdNextDaNangChat = Completer<Map<String, dynamic>>();

      final router = GoRouter(
        initialLocation: '/wandy-chat',
        routes: [
          GoRoute(
            path: '/wandy-chat',
            builder: (_, __) => const AiChatScreen(),
          ),
          GoRoute(
            path: '/other-screen',
            builder: (_, __) => const Scaffold(
              body: Center(child: Text('Màn hình khác')),
            ),
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(tester.view.resetViewInsets);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester, 6);

      final notifier = container.read(chatProvider.notifier);

      // Step 4: Start on A with keyboard open (held in-flight), switch to B, close keyboard, switch screen, and return!
      tester.view.viewInsets = const FakeViewPadding(bottom: 520);
      notifier.selectPlaceForChat(
        _hcmDaNangId,
        placeName: 'Bảo tàng Hồ Chí Minh',
        placeCity: 'Đà Nẵng',
      );
      await _pumpFrames(tester, 4);
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Giờ mở cửa ở đây?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await tester.pump(const Duration(milliseconds: 20));

      // Switch to Place B while A's response is still in-flight
      notifier.selectPlaceForChat(
        _btqnHaLongId,
        placeName: 'Bảo tàng Quảng Ninh',
        placeCity: 'Hạ Long',
      );
      await _pumpFrames(tester, 4);
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Ở đây mở cửa mấy giờ?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 6);

      // Close keyboard, navigate to another screen, A's late reply arrives, then return to Wandy
      tester.view.resetViewInsets();
      router.push('/other-screen');
      await _pumpFrames(tester, 6);
      expect(find.text('Màn hình khác'), findsOneWidget);

      backend.holdNextDaNangChat!.complete({
        'reply': 'Phản hồi muộn của Đà Nẵng không được lẫn sang Hạ Long.',
        'session_id': 'sess-late-dn',
        'retrieval_status': 'ok',
        'sources': <String>[],
      });
      backend.holdNextDaNangChat = null;
      await _pumpFrames(tester, 4);

      router.pop();
      await tester.pumpAndSettle();

      // Screen B still keeps exact place & content!
      expect(container.read(chatProvider).activePlaceId, _btqnHaLongId);
      expect(
        container.read(chatProvider).activePlaceDisplayLabel,
        'Bảo tàng Quảng Ninh · Hạ Long',
      );
      expect(find.textContaining('08:00 - 17:00'), findsOneWidget);
      expect(
        find.textContaining('Phản hồi muộn của Đà Nẵng'),
        findsNothing,
      );

      // Step 5a: Rapid double-tap "Thử lại" after network loss + Step 6 3-milestone separation
      backend.failNextChatOffline = true;
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Giá vé trẻ em ở đây?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 6);

      expect(find.byKey(const Key('ai_chat_retry_button')), findsOneWidget);
      expect(notifier.recentErrorTimingRecords, isNotEmpty);
      final errRec = notifier.recentErrorTimingRecords.last;
      expect(errRec.isErrorTurn, isTrue);
      expect(errRec.tapToUsefulMs, isNull);
      expect(errRec.tapToServerResponseMs, isNotNull);
      expect(errRec.tapToRenderMs, greaterThanOrEqualTo(errRec.tapToAckMs));

      final reqCountBeforeRetry = backend.chatRequests.length;
      backend.simulatedServerDelayMs = 60;
      await tester.tap(find.byKey(const Key('ai_chat_retry_button')));
      await tester.pump(const Duration(milliseconds: 10));
      // Rapid second retry tap while first retry is in-flight -> ignored!
      unawaited(notifier.retryLastMessage());
      await tester.pump(const Duration(milliseconds: 90));
      await _pumpFrames(tester, 6);

      expect(backend.chatRequests.length, reqCountBeforeRetry + 1);
      expect(
        container
            .read(chatProvider)
            .visibleMessages
            .where((m) => m.content == 'Giá vé trẻ em ở đây?')
            .length,
        1,
      );

      final ansRec = notifier.recentAnswerTimingRecords.last;
      expect(ansRec.isErrorTurn, isFalse);
      expect(ansRec.tapToAckMs, greaterThanOrEqualTo(1));
      expect(
        ansRec.tapToServerResponseMs!,
        greaterThanOrEqualTo(ansRec.tapToAckMs),
      );
      expect(
        ansRec.tapToRenderMs!,
        greaterThanOrEqualTo(ansRec.tapToServerResponseMs!),
      );

      // Step 5b: "Cuộc trò chuyện mới" (Xóa cuộc trò chuyện) starts a clean session while keeping entry place
      await tester.tap(
        find.byKey(const Key('ai_chat_clear_conversation_button')),
      );
      await _pumpFrames(tester, 6);
      expect(backend.deletedSessions, contains('sess-btqn'));
      expect(container.read(chatProvider).visibleMessages, isEmpty);
      expect(container.read(chatProvider).sessionId, isNull);
      expect(container.read(chatProvider).activePlaceId, _btqnHaLongId);

      // Next message sends session_id == null (fresh session!)
      backend.simulatedServerDelayMs = 0;
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Câu hỏi ở phiên mới tinh',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 6);
      expect(backend.chatRequests.last['session_id'], isNull);

      // Step 5c: Account A logs out -> Account B logs in -> Account B never sees Account A's history!
      expect(container.read(chatProvider).messages, isNotEmpty);
      final resetCallbackProvider = Provider<void Function()>((ref) {
        return () {
          resetSessionScopedState(ref, isAuthenticated: false);
          resetSessionScopedState(ref, isAuthenticated: true);
        };
      });
      container.read(resetCallbackProvider)();
      await _pumpFrames(tester, 4);
      expect(container.read(chatProvider).messages, isEmpty);
      expect(container.read(chatProvider).sessionId, isNull);
      expect(container.read(chatProvider).activePlaceId, isNull);
    },
  );
}
