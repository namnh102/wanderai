import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/router/app_router.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/widgets/verified_place_photo_box.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/auth/data/auth_social_port.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

const _screenshotOutDir = String.fromEnvironment(
  'SCREENSHOT_OUT_DIR',
  defaultValue: '',
);

const _btqnId = '8f2b5a69-1293-4efe-8fc5-3a74193edd0f';
const _baDuongId = '62a874a9-13e2-44d2-95b5-30e980b98965';
const _choHaLong2Id = '6215446b-2fdd-4014-aacf-23de6e45e264';
const _chamMuseumId = '6f871190-5596-46a2-99e5-5622a39e8625';

Future<void> _loadVietnameseFonts() async {
  final candidateFonts = <String>[
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
    r'C:\Windows\Fonts\segoeuii.ttf',
    r'C:\Windows\Fonts\segoeuisl.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf',
  ].map(File.new).where((f) => f.existsSync()).toList();

  final envFlutterRoot = Platform.environment['FLUTTER_ROOT'];
  final candidateMaterialDirs = <Directory>[
    if (envFlutterRoot != null && envFlutterRoot.isNotEmpty)
      Directory('$envFlutterRoot/bin/cache/artifacts/material_fonts'),
    Directory(r'D:\flutter\bin\cache\artifacts\material_fonts'),
    Directory(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts',
    ),
  ];
  final flutterFontDir = candidateMaterialDirs.firstWhere(
    (d) => d.existsSync(),
    orElse: () => Directory(r'D:\flutter\bin\cache\artifacts\material_fonts'),
  );

  final materialTtfFiles = flutterFontDir.existsSync()
      ? flutterFontDir
          .listSync()
          .whereType<File>()
          .where((f) {
            final lower = f.path.toLowerCase();
            return lower.endsWith('roboto-regular.ttf') ||
                lower.endsWith('roboto-medium.ttf') ||
                lower.endsWith('roboto-bold.ttf');
          })
          .toList()
      : const <File>[];

  for (final family in const [
    'Roboto',
    'Be Vietnam Pro',
    'Noto Sans',
    'Segoe UI',
    'Ahem',
  ]) {
    final loader = FontLoader(family);
    final sourceFiles =
        materialTtfFiles.isNotEmpty ? materialTtfFiles : candidateFonts;
    for (final f in sourceFiles) {
      final bytes = f.readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  if (flutterFontDir.existsSync()) {
    final iconsFiles = flutterFontDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('materialicons-regular.otf'))
        .toList();
    if (iconsFiles.isNotEmpty) {
      final icons = FontLoader('MaterialIcons');
      final bytes = iconsFiles.first.readAsBytesSync();
      icons.addFont(Future.value(ByteData.sublistView(bytes)));
      await icons.load();
    }
  }
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

void _writeUint32BE(BytesBuilder out, int value) {
  out.add([
    (value >> 24) & 0xFF,
    (value >> 16) & 0xFF,
    (value >> 8) & 0xFF,
    value & 0xFF,
  ]);
}

void _writeChunk(BytesBuilder out, String type, List<int> data) {
  _writeUint32BE(out, data.length);
  final typeBytes = ascii.encode(type);
  out.add(typeBytes);
  out.add(data);
  _writeUint32BE(out, _crc32([...typeBytes, ...data]));
}

Uint8List _buildGradientPng({
  required int width,
  required int height,
  required List<int> topRgb,
  required List<int> bottomRgb,
}) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    final t = y / (height <= 1 ? 1 : height - 1);
    final r = (topRgb[0] + (bottomRgb[0] - topRgb[0]) * t).round().clamp(0, 255);
    final g = (topRgb[1] + (bottomRgb[1] - topRgb[1]) * t).round().clamp(0, 255);
    final b = (topRgb[2] + (bottomRgb[2] - topRgb[2]) * t).round().clamp(0, 255);
    for (var x = 0; x < width; x++) {
      final wave = ((x + y) % 28 == 0) ? 14 : 0;
      raw.addByte((r + wave).clamp(0, 255));
      raw.addByte((g + wave).clamp(0, 255));
      raw.addByte((b + wave).clamp(0, 255));
      raw.addByte(255);
    }
  }
  final compressed = zlib.encode(raw.toBytes());
  final png = BytesBuilder(copy: false);
  png.add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  final ihdr = BytesBuilder(copy: false);
  _writeUint32BE(ihdr, width);
  _writeUint32BE(ihdr, height);
  ihdr.add(const [8, 6, 0, 0, 0]);
  _writeChunk(png, 'IHDR', ihdr.toBytes());
  _writeChunk(png, 'IDAT', compressed);
  _writeChunk(png, 'IEND', const []);
  return png.toBytes();
}

class _StubHttpHeaders implements HttpHeaders {
  @override
  void noSuchMethod(Invocation invocation) {}
}

class _StubHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final Uint8List _bytes;
  _StubHttpResponse(this._bytes);

  @override
  int get statusCode => 200;
  @override
  int get contentLength => _bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  HttpHeaders get headers => _StubHttpHeaders();
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  String get reasonPhrase => 'OK';
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  List<Cookie> get cookies => const [];
  @override
  X509Certificate? get certificate => null;
  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  Future<Socket> detachSocket() => throw UnimplementedError();

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) =>
      throw UnimplementedError();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

class _StubHttpRequest implements HttpClientRequest {
  @override
  final Uri uri;
  final Uint8List _bytes;
  @override
  final HttpHeaders headers = _StubHttpHeaders();
  _StubHttpRequest(this.uri, this._bytes);

  @override
  Future<HttpClientResponse> close() async => _StubHttpResponse(_bytes);
  @override
  Future<HttpClientResponse> get done => close();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpClient implements HttpClient {
  final Uint8List photoPng;
  final Uint8List mapPng;
  _StubHttpClient({required this.photoPng, required this.mapPng});

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _StubHttpRequest(url, url.host.contains('tile') ? mapPng : photoPng);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => getUrl(url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StaleThenFreshLocationService implements LocationService {
  bool returnStale = true;

  @override
  Future<LocationPermissionState> checkPermission() async =>
      LocationPermissionState.granted;

  @override
  Future<LocationPermissionState> requestPermission() async =>
      LocationPermissionState.granted;

  @override
  Future<bool> isServiceEnabled() async => true;

  @override
  Future<LocationFix> currentFix() async {
    final now = DateTime.now();
    if (returnStale) {
      return LocationFix(
        position: const LatLng(20.9502, 107.0735),
        accuracyMeters: 5,
        timestamp: now.subtract(const Duration(minutes: 10)),
        source: LocationFixSource.lastKnown,
      );
    }
    return LocationFix(
      position: const LatLng(20.9515, 107.0810),
      accuracyMeters: 6,
      timestamp: now,
      source: LocationFixSource.fresh,
    );
  }

  @override
  Future<LatLng> currentPosition() async => const LatLng(20.9515, 107.0810);

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<bool> openLocationSettings() async => true;
}

class _SixScreenBackendAdapter implements HttpClientAdapter {
  int loginCount = 0;
  bool failNextLoginOffline = false;
  Completer<void>? holdLoginCompleter;
  int bulkSaveCount = 0;

  final Map<String, Map<String, dynamic>> places = {
    _btqnId: {
      'id': _btqnId,
      'name': 'Bảo tàng Quảng Ninh',
      'nameEn': 'Quang Ninh Museum',
      'description':
          'Không gian trưng bày kiến trúc kính đen biểu tượng bên bờ vịnh Hạ Long với hệ thống hiện vật tự nhiên, lịch sử và ngành than.',
      'address': 'Đường Trần Quốc Nghiễn, Phường Hồng Hải, Hạ Long, Quảng Ninh',
      'latitude': 20.95092,
      'longitude': 107.08236,
      'rating': null,
      'reviewCount': 0,
      'coverImage': 'https://upload.wikimedia.org/wikipedia/commons/btqn.jpg',
      'images': ['https://upload.wikimedia.org/wikipedia/commons/btqn.jpg'],
      'isVerified': true,
      'provenanceCount': 2,
      'openingHours': '08:00–12:00, 13:00–17:00 (hàng ngày)',
      'category': {'name': 'museum'},
      'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
      'source': {
        'name': 'OpenStreetMap',
        'sourceId': 'way/401690007',
        'canonicalUrl': 'https://www.openstreetmap.org/way/401690007',
        'license': 'ODbL',
        'attribution': '© OpenStreetMap contributors',
      },
      'enrichmentMeta': {
        'firstImageLicense': 'CC BY-SA 4.0',
        'firstImageArtist': 'Bùi Thụy Đào Nguyên',
        'imageAttributions': [
          {
            'url': 'https://upload.wikimedia.org/wikipedia/commons/btqn.jpg',
            'commonsPageUrl':
                'https://commons.wikimedia.org/wiki/File:Bao_tang_Quang_Ninh.jpg',
            'license': 'CC BY-SA 4.0',
            'artist': 'Bùi Thụy Đào Nguyên',
            'title': 'Kiến trúc mặt kính Bảo tàng Quảng Ninh bên bờ vịnh',
          },
        ],
      },
      'operationalProvenance': {
        'checkedDate': '2026-11-27',
        'checkedDateDisplay': '27/11/2026',
        'primarySourceName': 'Bảo tàng – Thư viện Quảng Ninh',
        'primarySourceUrl':
            'https://baotangthuvienquangninh.vn/chi-tiet-tin-tuc/thong-tin-gia-ve-tham-quan-bao-tang-quang-ninh.html',
        'corroboratingUrls': ['https://www.openstreetmap.org/way/401690007'],
        'ticketPriceStatus': 'verified',
        'ticketPriceSummary':
            'Người lớn: 40.000đ/lượt · Sinh viên/học viên: 20.000đ/lượt · Trẻ em: 10.000đ/lượt (<1,2m: miễn phí)',
        'ticketTiers': 'Áp dụng tất cả các ngày mở cửa trong tuần.',
        'openingHoursStatus': 'verified',
        'openingHoursSummary':
            '08:00–12:00, 13:00–17:00 (tất cả các ngày trong tuần)',
        'openingHoursNote': 'Trừ ngày Mồng 1 Tết Nguyên đán.',
        'missingOrUnverifiedFields': <Map<String, dynamic>>[],
      },
    },
    _baDuongId: {
      'id': _baDuongId,
      'name': 'Bánh Xèo Bà Dưỡng',
      'description': 'Quán bánh xèo và nem lụi lâu năm trong kiệt Hoàng Diệu.',
      'address': 'K280/23 Hoàng Diệu, Hải Châu, Đà Nẵng',
      'latitude': 16.05914,
      'longitude': 108.21792,
      'rating': null,
      'reviewCount': 0,
      'coverImage':
          'https://thumb.wikimedia.org/wikipedia/commons/thumb/6/64/Banh_xeo_restaurant_%2849373958091%29.jpg/960px-Banh_xeo_restaurant_%2849373958091%29.jpg',
      'images': [
        'https://thumb.wikimedia.org/wikipedia/commons/thumb/6/64/Banh_xeo_restaurant_%2849373958091%29.jpg/960px-Banh_xeo_restaurant_%2849373958091%29.jpg',
      ],
      'isVerified': true,
      'provenanceCount': 2,
      'openingHours':
          '09:30–21:00 (Visit Da Nang) · Mo-Su 09:30-21:30 (OpenStreetMap)',
      'category': {'name': 'restaurant'},
      'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
      'source': {
        'name': 'OpenStreetMap',
        'sourceId': 'node/4541527689',
        'canonicalUrl': 'https://www.openstreetmap.org/node/4541527689',
        'license': 'ODbL',
      },
      'enrichmentMeta': {
        'firstImageLicense': 'CC BY 2.0',
        'firstImageArtist': 'Wikimedia Commons',
        'imageAttributions': [
          {
            'url':
                'https://thumb.wikimedia.org/wikipedia/commons/thumb/6/64/Banh_xeo_restaurant_%2849373958091%29.jpg/960px-Banh_xeo_restaurant_%2849373958091%29.jpg',
            'commonsPageUrl':
                'https://commons.wikimedia.org/wiki/File:Banh_xeo_restaurant_(49373958091).jpg',
            'license': 'CC BY 2.0',
            'artist': 'Wikimedia Commons',
            'title': 'Bánh Xèo Bà Dưỡng Đà Nẵng',
          },
        ],
      },
      'operationalProvenance': {
        'checkedDate': '2026-11-30',
        'checkedDateDisplay': '30/11/2026',
        'primarySourceName': 'Visit Da Nang & OpenStreetMap (đối chiếu 2 nguồn)',
        'primarySourceUrl': 'https://visitdanang.travel/vi/banh-xeo-ba-duong',
        'corroboratingUrls': ['https://www.openstreetmap.org/node/4541527689'],
        'ticketPriceStatus': 'unverified',
        'ticketPriceSummary': null,
        'ticketTiers': null,
        'openingHoursStatus': 'partial_conflict',
        'openingHoursSummary':
            '09:30–21:00 (Visit Da Nang) · Mo-Su 09:30-21:30 (OpenStreetMap)',
        'openingHoursNote':
            'Hai nguồn ghi giờ đóng cửa khác nhau: Visit Da Nang ghi 09:30–21:00; OpenStreetMap ghi Mo-Su 09:30-21:30. Từ sau 21:00 chưa thể khẳng định chắc chắn còn phục vụ.',
        'missingOrUnverifiedFields': [
          {
            'field': 'closing_time_conflict',
            'label': 'Giờ đóng cửa buổi tối (21:00 hay 21:30)',
            'status': 'chưa xác minh',
            'reason':
                'Visit Da Nang ghi đóng cửa lúc 21:00 trong khi OpenStreetMap ghi 21:30; cần gọi xác nhận trước khi đến sau 21:00.',
          },
          {
            'field': 'restaurant_price_range',
            'label': 'Khoảng giá món ăn hiện hành',
            'status': 'chưa xác minh',
            'reason':
                'Quán chưa công bố bảng giá trực tuyến chính thức năm 2026.',
          },
        ],
      },
    },
    _choHaLong2Id: {
      'id': _choHaLong2Id,
      'name': 'Chợ Hạ Long II',
      'address':
          'Khu vực ngã tư Loong Toòng (giáp phố Tô Hiến Thành – Lê Lợi), Phường Hồng Gai (trước là P. Yết Kiêu / Trần Hưng Đạo), Quảng Ninh',
      'latitude': 20.95826,
      'longitude': 107.08499,
      'rating': null,
      'reviewCount': 0,
      'coverImage': null,
      'images': <String>[],
      'isVerified': true,
      'provenanceCount': 1,
      'openingHours': null,
      'category': {'name': 'market'},
      'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
      'source': {
        'name': 'OpenStreetMap',
        'sourceId': 'way/673558390',
        'canonicalUrl': 'https://www.openstreetmap.org/way/673558390',
        'license': 'ODbL',
      },
      'operationalProvenance': {
        'checkedDate': '2026-12-02',
        'checkedDateDisplay': '02/12/2026',
        'primarySourceName':
            'Cổng TTĐT tỉnh Quảng Ninh, Báo Quảng Ninh & OpenStreetMap',
        'primarySourceUrl': 'https://baoquangninh.vn',
        'corroboratingUrls': [
          'https://quangninh.gov.vn',
          'https://www.openstreetmap.org/way/673558390',
        ],
        'ticketPriceStatus': 'unverified',
        'ticketPriceSummary': null,
        'ticketTiers': null,
        'openingHoursStatus': 'unverified',
        'openingHoursSummary': null,
        'openingHoursNote':
            'Tọa độ OSM way/673558390 (20.95826, 107.08499) nằm tại ngã tư Loong Toòng (giáp phố Tô Hiến Thành – Lê Lợi; trước thuộc P. Yết Kiêu sáp nhập P. Trần Hưng Đạo, nay thuộc P. Hồng Gai). Chưa có số nhà niêm yết hay giờ đóng/mở trực tuyến chính thức của Ban quản lý chợ.',
        'missingOrUnverifiedFields': [
          {
            'field': 'opening_hours',
            'label': 'Giờ hoạt động của chợ',
            'status': 'chưa xác minh',
            'reason': 'Chưa có bảng giờ quản lý chợ công bố trực tuyến.',
          },
        ],
      },
    },
    _chamMuseumId: {
      'id': _chamMuseumId,
      'name': 'Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng',
      'address': 'Số 02 Đường 2 Tháng 9, Hải Châu, Đà Nẵng',
      'latitude': 16.06045,
      'longitude': 108.22355,
      'rating': null,
      'reviewCount': 0,
      'coverImage': 'https://upload.wikimedia.org/wikipedia/commons/cham.jpg',
      'images': ['https://upload.wikimedia.org/wikipedia/commons/cham.jpg'],
      'isVerified': true,
      'provenanceCount': 2,
      'openingHours': '07:00–17:00 hàng ngày',
      'category': {'name': 'museum'},
      'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
      'source': {
        'name': 'OpenStreetMap',
        'sourceId': 'way/89105390',
        'canonicalUrl': 'https://www.openstreetmap.org/way/89105390',
      },
    },
  };

  Map<String, dynamic> savedTrip = {
    'id': 'trip-hl-001',
    'userId': 'user-new-1',
    'title': 'Cuối tuần Hạ Long & Đà Nẵng',
    'description': 'Chuyến đi tự lập từ Wandy AI',
    'destinationId': 'dest-hl',
    'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
    'status': 'DRAFT',
    'totalBudget': 500000,
    'currency': 'VND',
    'travelStyle': 'COMFORT',
    'interests': ['culture_history', 'museum', 'food_cuisine'],
    'itineraries': <Map<String, dynamic>>[],
  };

  ResponseBody _json(int code, Map<String, dynamic> body) {
    return ResponseBody.fromString(
      jsonEncode(body),
      code,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  Future<Map<String, dynamic>> _decodeBody(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) async {
    final raw = options.data;
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.isNotEmpty) {
      return jsonDecode(raw) as Map<String, dynamic>;
    }
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((c) => c).toList();
      if (bytes.isNotEmpty) {
        return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      }
    }
    return <String, dynamic>{};
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();

    if (method == 'POST' && path == '/auth/login') {
      loginCount++;
      final data = await _decodeBody(options, requestStream);
      if (holdLoginCompleter != null) {
        await holdLoginCompleter!.future;
      }
      if (failNextLoginOffline) {
        failNextLoginOffline = false;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'Network unreachable',
        );
      }
      if (data['password'] == 'wrongpass') {
        return _json(401, {
          'statusCode': 401,
          'errorCode': 'INVALID_CREDENTIALS',
          'message': 'Email hoặc mật khẩu không đúng.',
        });
      }
      return _json(200, {
        'success': true,
        'data': {
          'access_token': 'jwt-access-1',
          'refresh_token': 'jwt-refresh-1',
          'user': {'id': 'user-new-1', 'email': data['email']},
        },
      });
    }

    if (method == 'GET' && path == '/users/me') {
      return _json(200, {
        'success': true,
        'data': {
          'id': 'user-new-1',
          'email': 'khachmoi@gomate.vn',
          'profile': {'displayName': 'Minh Anh'},
          'preferences': {
            'interests': ['culture_history', 'food_cuisine'],
          },
        },
      });
    }

    if (method == 'GET' && path == '/destinations') {
      return _json(200, {
        'success': true,
        'data': {
          'items': [
            {
              'id': 'dest-hl',
              'name': 'Hạ Long',
              'slug': 'ha-long',
              'province': 'Quảng Ninh',
              'region': 'north',
              'isPopular': true,
              'rating': 4.8,
              'reviewCount': 61,
              '_count': {'places': 12},
            },
            {
              'id': 'dest-dn',
              'name': 'Đà Nẵng',
              'slug': 'da-nang',
              'province': 'Đà Nẵng',
              'region': 'central',
              'isPopular': true,
              'rating': 4.7,
              'reviewCount': 50,
              '_count': {'places': 15},
            },
          ],
        },
      });
    }

    if (method == 'GET' && path == '/places/trending') {
      return _json(200, {
        'success': true,
        'data': {
          'items': [
            places[_chamMuseumId]!,
            places[_choHaLong2Id]!,
            places[_btqnId]!,
            places[_baDuongId]!,
          ],
        },
      });
    }

    if (method == 'GET' && path == '/places') {
      return _json(200, {
        'success': true,
        'data': {
          'items': [
            places[_btqnId]!,
            places[_baDuongId]!,
            places[_choHaLong2Id]!,
            places[_chamMuseumId]!,
          ],
        },
      });
    }

    if (method == 'GET' && path == '/places/nearby') {
      return _json(200, {
        'success': true,
        'data': [
          places[_btqnId]!,
          places[_baDuongId]!,
          places[_choHaLong2Id]!,
          places[_chamMuseumId]!,
        ],
      });
    }

    final placeDetailMatch = RegExp(r'^/places/([^/]+)$').firstMatch(path);
    if (method == 'GET' && placeDetailMatch != null) {
      final id = placeDetailMatch.group(1)!;
      final p = places[id];
      if (p != null) {
        return _json(200, {'success': true, 'data': p});
      }
    }

    if (method == 'GET' && path.endsWith('/youtube-updates')) {
      return _json(200, {
        'success': true,
        'data': {
          'total': 0,
          'items': <dynamic>[],
          'cityFallbackTotal': 0,
          'cityFallbackItems': <dynamic>[],
        },
      });
    }

    if (method == 'GET' && path.startsWith('/notifications')) {
      return _json(200, {
        'success': true,
        'data': {'items': <dynamic>[], 'unreadCount': 0},
      });
    }

    if (method == 'POST' && path == '/ai/chat') {
      final body = await _decodeBody(options, requestStream);
      final msg = (body['message'] as String? ?? '').toLowerCase();
      if (msg.contains('21:15')) {
        return _json(200, {
          'success': true,
          'data': {
            'reply':
                'Lúc **21:15** chưa thể khẳng định chắc chắn **Bánh Xèo Bà Dưỡng** (restaurant) còn phục vụ: [Visit Da Nang](https://visitdanang.travel/vi/banh-xeo-ba-duong) ghi đóng cửa lúc **21:00**, còn [OpenStreetMap](https://www.openstreetmap.org/node/4541527689) ghi **21:30**. Bạn nên đến trước 21:00 hoặc hỏi xác nhận trước khi ghé.',
            'session_id': 'sess-ui-1',
            'retrieval_status': 'ok',
            'sources': [
              'https://visitdanang.travel/vi/banh-xeo-ba-duong',
              'https://www.openstreetmap.org/node/4541527689',
            ],
            'videos': <dynamic>[],
            'photos': <dynamic>[],
          },
        });
      }
      if (msg.contains('ảnh') && msg.contains('video')) {
        return _json(200, {
          'success': true,
          'data': {
            'reply':
                'Dưới đây là ảnh tư liệu đã xác minh và video tham khảo về **Bảo tàng Quảng Ninh** để bạn xem trước không gian và lập lịch ghé thăm.',
            'session_id': 'sess-ui-1',
            'retrieval_status': 'ok',
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt':
                  'Lập lịch một buổi sáng đi Bảo tàng Quảng Ninh từ 09:00 đến 10:30 cho 2 người lớn + 1 sinh viên ngân sách 500k',
              'party_size': 3,
              'party_description': '2 người lớn + 1 sinh viên',
              'time_window_start': '09:00',
              'time_window_end': '10:30',
              'total_budget': 500000,
              'interests': ['culture_history', 'museum'],
              'place_id': _btqnId,
              'place_name': 'Bảo tàng Quảng Ninh',
            },
            'sources': [
              'https://baotangthuvienquangninh.vn/chi-tiet-tin-tuc/thong-tin-gia-ve-tham-quan-bao-tang-quang-ninh.html',
            ],
            'photo_status': 'ok',
            'photo_place_id': _btqnId,
            'photo_place_name': 'Bảo tàng Quảng Ninh',
            'photos': [
              {
                'image_url':
                    'https://upload.wikimedia.org/wikipedia/commons/btqn.jpg',
                'caption': 'Kiến trúc mặt kính Bảo tàng Quảng Ninh bên bờ vịnh',
                'artist': 'Bùi Thụy Đào Nguyên',
                'license': 'CC BY-SA 4.0',
                'source_name': 'Wikimedia Commons (CC BY-SA 4.0)',
                'source_url':
                    'https://commons.wikimedia.org/wiki/File:Bao_tang_Quang_Ninh.jpg',
                'place_id': _btqnId,
                'place_name': 'Bảo tàng Quảng Ninh',
              },
            ],
            'videos': [
              {
                'title': 'Trải nghiệm thực tế không gian Bảo tàng Quảng Ninh',
                'channel_name': 'Du lịch Quảng Ninh Official',
                'url': 'https://www.youtube.com/results?search_query=Bao+tang+Quang+Ninh',
                'source_mode': 'curated_fallback',
                'is_fallback': true,
                'badge_label': 'Video đã chọn',
                'open_button_label': 'Mở nguồn',
              },
            ],
            'video_trace': {
              'place_id': _btqnId,
              'place_name': 'Bảo tàng Quảng Ninh',
              'actual_query': 'Bảo tàng Quảng Ninh Hạ Long',
              'tool_called': 'search_poi_experience_videos',
              'search_mode': 'curated_fallback',
            },
          },
        });
      }
      return _json(200, {
        'success': true,
        'data': {
          'reply': 'Mình sẵn sàng hỗ trợ bạn.',
          'session_id': 'sess-ui-1',
          'retrieval_status': 'ok',
        },
      });
    }

    if (method == 'GET' && path == '/trips') {
      return _json(200, {
        'success': true,
        'data': [savedTrip],
      });
    }

    if (method == 'GET' && path == '/trips/trip-hl-001') {
      return _json(200, {'success': true, 'data': savedTrip});
    }

    if (method == 'POST' && path == '/trips/trip-hl-001/ai-plan') {
      final reqBody = await _decodeBody(options, requestStream);
      final reqStart = (reqBody['timeWindowStart'] as String?) ?? '09:00';
      final reqEnd = (reqBody['timeWindowEnd'] as String?) ?? '10:30';
      return _json(200, {
        'success': true,
        'data': {
          'tripId': 'trip-hl-001',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'dayCountSource': 'EXPLICIT_SINGLE_SESSION',
          'isDefaultDayCount': false,
          'dayCountExplanationVi': 'Đã lập đúng 1 buổi sáng theo yêu cầu của bạn.',
          'overview':
              'Lịch trình buổi sáng gọn trong khung $reqStart–$reqEnd cho đoàn 2 người lớn + 1 sinh viên.',
          'bestTimeToVisit': 'Buổi sáng',
          'preservedContext': {
            'partySize': 3,
            'partyDescription': '2 người lớn + 1 sinh viên',
            'timeWindowStart': reqStart,
            'timeWindowEnd': reqEnd,
            'totalBudget': 500000,
            'interests': ['culture_history', 'museum'],
          },
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 100000,
            'knownCostTotal': 100000,
            'unknownCostItemCount': 2,
            'costStatus': 'PARTIAL_UNKNOWN',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': false,
            'summaryText': 'Đã xác minh 100.000đ · 2 khoản chưa biết giá',
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 100000,
              'verifiedPlaceCostItemCount': 1,
              'verifiedFreeItemCount': 0,
              'unverifiedAiEstimatedCostTotal': 0,
              'unverifiedAiEstimatedItemCount': 0,
              'unknownCostItemCount': 2,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-12-06',
              'title': 'Khám phá cung đường biển Hòn Gai',
              'dayCost': 100000,
              'unknownCostItemCount': 2,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': reqStart,
                  'endTime': '09:45',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': _btqnId,
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': 100000,
                  'costStatus': 'VERIFIED',
                  'costSourceVerified': true,
                  'notes':
                      '[Nguồn giá đã xác minh: 2 người lớn × 40.000đ + 1 sinh viên × 20.000đ = 100.000đ]',
                },
                {
                  'orderIndex': 2,
                  'startTime': '09:50',
                  'endTime': '10:15',
                  'activity': 'Dạo khu ẩm thực Chợ Hạ Long II',
                  'placeId': _choHaLong2Id,
                  'placeName': 'Chợ Hạ Long II',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 3,
                  'startTime': '10:15',
                  'endTime': reqEnd,
                  'activity': 'Thưởng thức bữa ăn địa phương',
                  'placeId': _baDuongId,
                  'placeName': 'Bánh Xèo Bà Dưỡng',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
              ],
            },
          ],
        },
      });
    }

    if ((method == 'POST' || method == 'PUT') &&
        path == '/trips/trip-hl-001/itinerary/bulk') {
      bulkSaveCount++;
      savedTrip = {
        ...savedTrip,
        'status': 'PLANNED',
        'costSummaryText': 'Đã xác minh 100.000đ · 2 khoản chưa biết giá',
        'costProvenanceBreakdown': {
          'verifiedPlaceCostTotal': 100000,
          'verifiedPlaceCostItemCount': 1,
          'verifiedFreeItemCount': 0,
          'unverifiedAiEstimatedCostTotal': 0,
          'unverifiedAiEstimatedItemCount': 0,
          'unknownCostItemCount': 2,
        },
        'itineraries': [
          {
            'id': 'itin-saved-1',
            'tripId': 'trip-hl-001',
            'dayNumber': 1,
            'date': '2026-12-06T00:00:00.000Z',
            'title': 'Khám phá cung đường biển Hòn Gai',
            'items': [
              {
                'id': 'saved-item-1',
                'itineraryId': 'itin-saved-1',
                'orderIndex': 1,
                'startTime': '09:00',
                'endTime': '09:45',
                'activity': 'Tham quan Bảo tàng Quảng Ninh',
                'placeId': _btqnId,
                'estimatedCost': 100000,
                'costStatus': 'VERIFIED',
                'costSourceVerified': true,
                'place': {
                  'id': _btqnId,
                  'name': 'Bảo tàng Quảng Ninh',
                  'latitude': 20.95092,
                  'longitude': 107.08236,
                },
              },
              {
                'id': 'saved-item-2',
                'itineraryId': 'itin-saved-1',
                'orderIndex': 2,
                'startTime': '09:50',
                'endTime': '10:15',
                'activity': 'Dạo khu ẩm thực Chợ Hạ Long II',
                'placeId': _choHaLong2Id,
                'estimatedCost': null,
                'costStatus': 'UNKNOWN',
                'place': {
                  'id': _choHaLong2Id,
                  'name': 'Chợ Hạ Long II',
                  'latitude': 20.95826,
                  'longitude': 107.08499,
                },
              },
              {
                'id': 'saved-item-3',
                'itineraryId': 'itin-saved-1',
                'orderIndex': 3,
                'startTime': '10:15',
                'endTime': '10:30',
                'activity': 'Thưởng thức bữa ăn địa phương',
                'placeId': _baDuongId,
                'estimatedCost': null,
                'costStatus': 'UNKNOWN',
                'place': {
                  'id': _baDuongId,
                  'name': 'Bánh Xèo Bà Dưỡng',
                  'latitude': 16.05914,
                  'longitude': 108.21792,
                },
              },
            ],
          },
        ],
      };
      return _json(200, {'success': true, 'data': savedTrip});
    }

    return _json(404, {'message': 'Not found: $path'});
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _capturePhonePng(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  if (_screenshotOutDir.isEmpty) return;
  await _pumpFrames(tester, 4);
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final pngBytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return byteData!.buffer.asUint8List();
  });
  final dir = Directory(_screenshotOutDir);
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File('${dir.path}${Platform.pathSeparator}$fileName')
      .writeAsBytesSync(pngBytes!);
}

void main() {
  late HttpOverrides? prevHttpOverrides;
  late Uint8List photoPng;
  late Uint8List mapPng;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
      return Directory.systemTemp.path;
    });
    await _loadVietnameseFonts();
    photoPng = _buildGradientPng(
      width: 240,
      height: 150,
      topRgb: const [18, 59, 67],
      bottomRgb: const [15, 118, 110],
    );
    mapPng = _buildGradientPng(
      width: 256,
      height: 256,
      topRgb: const [228, 242, 238],
      bottomRgb: const [204, 230, 224],
    );
    prevHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _TestHttpOverrides(
      photoPng: photoPng,
      mapPng: mapPng,
    );
  });

  tearDownAll(() {
    HttpOverrides.global = prevHttpOverrides;
  });

  testWidgets(
    'Full 6-screen new-user journey: Login -> Khám phá -> Chi tiết (3 real POIs) -> Wandy -> Preview -> Chuyến đã lưu',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      final backend = _SixScreenBackendAdapter();
      final locationService = _StaleThenFreshLocationService();
      final unconfiguredSocial = SdkAuthSocialPort(
        googleServerClientId: '',
        facebookAppId: '',
        platformOverride: TargetPlatform.android,
      );

      final container = ProviderContainer(
        overrides: [
          authSocialPortProvider.overrideWithValue(unconfiguredSocial),
          locationServiceProvider.overrideWithValue(locationService),
          placeDetailPollIntervalProvider.overrideWithValue(null),
          placePhotoProviderBuilderProvider.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final epoch = ref.read(sessionEpochControllerProvider);
            return createApiClient(
              baseUrlOverride: 'http://localhost:3000',
              sessionEpoch: epoch,
            )..httpClientAdapter = backend;
          }),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(appRouterProvider);
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        ),
      );
      await _pumpFrames(tester, 8);

      // ── 1. LOGIN SCREEN ──
      expect(find.byKey(const Key('login_social_config_notice')), findsNothing);
      expect(find.byKey(const Key('login_google_button')), findsNothing);
      expect(find.byKey(const Key('login_facebook_button')), findsNothing);

      // Open soft keyboard -> login CTA remains accessible without RenderFlex overflow
      tester.view.viewInsets = const FakeViewPadding(bottom: 560);
      await _pumpFrames(tester, 3);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const Key('login_email_input')),
        'khachmoi@gomate.vn',
      );
      await tester.enterText(
        find.byKey(const Key('login_password_input')),
        'wrongpass',
      );
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await _pumpFrames(tester, 5);
      expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
      expect(find.textContaining('Kiểm tra lại mật khẩu'), findsOneWidget);

      tester.view.resetViewInsets();
      await _pumpFrames(tester, 2);

      // Offline attempt -> Thử lại
      await tester.enterText(
        find.byKey(const Key('login_password_input')),
        'gomate2026',
      );
      backend.failNextLoginOffline = true;
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await _pumpFrames(tester, 5);
      expect(find.text('Thử lại'), findsOneWidget);

      // Single-flight rapid double-tap check while login request is in flight
      final countBeforeRapidTap = backend.loginCount;
      backend.holdLoginCompleter = Completer<void>();
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tap(
        find.byKey(const Key('login_submit_button')),
        warnIfMissed: false,
      );
      expect(backend.loginCount - countBeforeRapidTap, 1);
      backend.holdLoginCompleter!.complete();
      backend.holdLoginCompleter = null;
      await _pumpFrames(tester, 12);

      // ── 2. KHÁM PHÁ (DISCOVER) ──
      final mainScrollFinder = find.byKey(
        const PageStorageKey<String>('home_discover_scroll_view'),
      );
      expect(mainScrollFinder, findsOneWidget);
      await _capturePhonePng(tester, boundaryKey, '00_kham_pha_top.png');

      final mainVerticalScrollable = find
          .descendant(
            of: mainScrollFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;

      // Scroll to bring horizontal place cards (photo + missing-photo on same row) into view
      await tester.scrollUntilVisible(
        find.text('Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng'),
        180,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 4);
      expect(
        find.text('Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng'),
        findsWidgets,
      );
      expect(find.text('Chưa có ảnh'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capturePhonePng(tester, boundaryKey, '01_kham_pha_discover.png');

      // Verify scroll preservation when opening Chi tiết and tapping Quay lại
      await tester.drag(mainScrollFinder, const Offset(0, -180));
      await _pumpFrames(tester, 4);
      final scrollableBefore =
          tester.state<ScrollableState>(mainVerticalScrollable);
      final savedOffset = scrollableBefore.position.pixels;
      expect(savedOffset, greaterThan(200));

      // Open POI 1: Bảo tàng Quảng Ninh
      await tester.scrollUntilVisible(
        find.byKey(const Key('home_place_$_btqnId')),
        160,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 3);
      final savedOffsetBeforeDetail =
          tester.state<ScrollableState>(mainVerticalScrollable).position.pixels;
      await tester.tap(find.byKey(const Key('home_place_$_btqnId')));
      await _pumpFrames(tester, 8);

      // ── 3. CHI TIẾT ĐỊA ĐIỂM (3 REAL POIs) ──
      // POI 1: Bảo tàng Quảng Ninh (verified tiered prices + #125 stale GPS label)
      expect(
        find.textContaining('Người lớn: 40.000đ/lượt · Sinh viên/học viên: 20.000đ/lượt'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Vị trí lần cuối · 10 phút trước'),
        findsWidgets,
      );
      await _capturePhonePng(
        tester,
        boundaryKey,
        '02_chi_tiet_bao_tang_quang_ninh.png',
      );

      // Tap Quay lại -> verify Discover scroll offset preserved!
      await tester.tap(find.byKey(const Key('place_detail_back')));
      await _pumpFrames(tester, 6);
      final scrollableAfter =
          tester.state<ScrollableState>(mainVerticalScrollable);
      expect(
        scrollableAfter.position.pixels,
        closeTo(savedOffsetBeforeDetail, 1.0),
      );

      // POI 2: Bánh Xèo Bà Dưỡng (2 conflicting closing hours sources + Chưa biết giá)
      router.push('/places/$_baDuongId');
      await _pumpFrames(tester, 8);
      expect(
        find.byKey(const Key('place_detail_hours_conflict_box')),
        findsOneWidget,
      );
      expect(
        find.text('Hai nguồn ghi giờ đóng cửa khác nhau'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_hours_conflict_advice')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_unknown_price_badge')),
        findsOneWidget,
      );
      expect(find.text('Chưa biết giá'), findsOneWidget);
      await _capturePhonePng(
        tester,
        boundaryKey,
        '03_chi_tiet_banh_xeo_ba_duong.png',
      );
      router.pop();
      await _pumpFrames(tester, 4);

      // POI 3: Chợ Hạ Long II (missing photo placeholder + Chưa biết giá)
      router.push('/places/$_choHaLong2Id');
      await _pumpFrames(tester, 8);
      expect(
        find.byKey(const Key('place_detail_no_photo_placeholder')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_unknown_price_badge')),
        findsOneWidget,
      );
      await _capturePhonePng(
        tester,
        boundaryKey,
        '04_chi_tiet_cho_ha_long_2.png',
      );
      router.pop();
      await _pumpFrames(tester, 4);

      // ── 4. CHAT WANDY ──
      router.push('/places/$_btqnId');
      await _pumpFrames(tester, 6);
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await _pumpFrames(tester, 6);

      // Turn A: Ask "21:15 còn ăn được không?" -> direct answer at top, no media cards, no raw `(restaurant)` slug
      await tester.enterText(
        find.byType(TextField),
        '21:15 còn ăn được không?',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await _pumpFrames(tester, 8);
      expect(find.textContaining('Visit Da Nang'), findsWidgets);
      expect(find.textContaining('](https://'), findsNothing);
      expect(find.textContaining('(Nhà hàng)'), findsOneWidget);
      expect(find.textContaining('(restaurant)'), findsNothing);
      expect(find.text('Video đã chọn'), findsNothing);

      // Turn B: Ask "Cho xem ảnh và video" -> shows right place, photo author, and "Video đã chọn"
      await tester.enterText(
        find.byType(TextField),
        'Cho xem ảnh và video',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await _pumpFrames(tester, 10);
      expect(
        find.text('Tác giả: Bùi Thụy Đào Nguyên'),
        findsOneWidget,
      );
      expect(find.text('Video đã chọn'), findsOneWidget);
      await _capturePhonePng(tester, boundaryKey, '05_wandy_chat_media.png');

      // ── 5. XEM TRƯỚC (PREVIEW) & ÁP DỤNG ──
      final planBtn = find.text('Lập lịch cho chuyến đi');
      await tester.ensureVisible(planBtn);
      await tester.tap(planBtn);
      await _pumpFrames(tester, 8);

      // Pick trip in bottom sheet
      await tester.tap(find.byKey(const Key('wandy_trip_option_trip-hl-001')));
      await _pumpFrames(tester, 10);

      expect(
        find.byKey(const Key('ai_plan_wandy_handoff_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('ai_plan_constraints_cluster')),
        findsNothing,
      );
      expect(find.textContaining('09:00 - 10:30'), findsOneWidget);
      expect(find.textContaining('2 người lớn + 1 sinh viên'), findsWidgets);
      expect(find.textContaining('Bộ lập lịch C4'), findsNothing);
      expect(find.text('Tham quan Bảo tàng Quảng Ninh'), findsOneWidget);
      final previewCostFinder =
          find.text('Đã xác minh 100.000đ · 2 khoản chưa biết giá');
      if (previewCostFinder.evaluate().isEmpty) {
        final previewScrollable = find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        await tester.scrollUntilVisible(
          previewCostFinder,
          160,
          scrollable: previewScrollable,
        );
        await _pumpFrames(tester, 4);
      }
      expect(previewCostFinder, findsOneWidget);
      await _capturePhonePng(tester, boundaryKey, '06_ai_plan_preview.png');

      // Tap Áp dụng vào chuyến đi
      await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
      await _pumpFrames(tester, 10);
      expect(backend.bulkSaveCount, 1);

      // ── 6. MỞ LẠI CHUYẾN ĐÃ LƯU ──
      router.go('/trips');
      await _pumpFrames(tester, 8);
      expect(
        find.text('Đã xác minh 100.000đ · 2 khoản chưa biết giá'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('trip_card_trip-hl-001')));
      await _pumpFrames(tester, 8);

      expect(
        find.byKey(const Key('saved_trip_cost_summary_card')),
        findsOneWidget,
      );
      expect(
        find.text('Đã xác minh 100.000đ · 2 khoản chưa biết giá'),
        findsOneWidget,
      );
      expect(find.text('Thoải mái'), findsOneWidget);
      expect(find.text('COMFORT'), findsNothing);
      expect(find.text('Văn hóa & Lịch sử'), findsOneWidget);
      expect(find.text('culture_history'), findsNothing);
      await _capturePhonePng(
        tester,
        boundaryKey,
        '07_saved_trip_reopened.png',
      );
      if (find.text('Chi phí: 100.000đ · Đã xác minh').evaluate().isEmpty) {
        final tripScrollable = find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Chi phí: 100.000đ · Đã xác minh'),
          180,
          scrollable: tripScrollable,
        );
        await _pumpFrames(tester, 4);
      }
      expect(find.text('Tham quan Bảo tàng Quảng Ninh'), findsOneWidget);
      expect(find.text('Chi phí: 100.000đ · Đã xác minh'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await _pumpFrames(tester, 4);
      expect(find.text('Chi phí: Chưa biết giá'), findsNWidgets(2));
      // Drain flutter_cache_manager's 10-second cleanup timer before tearDown
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'Discover horizontal cards scale cleanly at textScaler 1.5x with zero RenderFlex overflow',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'jwt-access-1',
        'refresh_token': 'jwt-refresh-1',
      });
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = _SixScreenBackendAdapter();
      final container = ProviderContainer(
        overrides: [
          authSocialPortProvider.overrideWithValue(
            SdkAuthSocialPort(
              googleServerClientId: '',
              facebookAppId: '',
              platformOverride: TargetPlatform.android,
            ),
          ),
          locationServiceProvider.overrideWithValue(
            _StaleThenFreshLocationService(),
          ),
          placePhotoProviderBuilderProvider.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final epoch = ref.read(sessionEpochControllerProvider);
            return createApiClient(
              baseUrlOverride: 'http://localhost:3000',
              sessionEpoch: epoch,
            )..httpClientAdapter = backend;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 780),
              textScaler: TextScaler.linear(1.5),
            ),
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: container.read(appRouterProvider),
            ),
          ),
        ),
      );
      await _pumpFrames(tester, 10);
      expect(tester.takeException(), isNull);
      final mainScrollFinder = find.byKey(
        const PageStorageKey<String>('home_discover_scroll_view'),
      );
      final mainVerticalScrollable = find
          .descendant(
            of: mainScrollFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng'),
        220,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 4);
      expect(tester.takeException(), isNull);
      expect(
        find.text('Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng'),
        findsWidgets,
      );
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'PR #128 QA fixes: search Back preservation (BUG-03), Wandy Back nav (BUG-04), Gboard roomy chat >= 250dp (BUG-05), 1-tap clear prefill (BUG-06), clear chat keeps POI (BUG-07), 1.30x dialog/AppBar (BUG-08), and honest list badges',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'jwt-access-1',
        'refresh_token': 'jwt-refresh-1',
      });
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2.0;
      tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 32);
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
        tester.view.resetViewInsets();
      });

      final backend = _SixScreenBackendAdapter();
      final boundaryKey = GlobalKey();
      final container = ProviderContainer(
        overrides: [
          authSocialPortProvider.overrideWithValue(
            SdkAuthSocialPort(
              googleServerClientId: '',
              facebookAppId: '',
              platformOverride: TargetPlatform.android,
            ),
          ),
          locationServiceProvider.overrideWithValue(
            _StaleThenFreshLocationService(),
          ),
          placePhotoProviderBuilderProvider.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          placeDetailPollIntervalProvider.overrideWithValue(null),
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final epoch = ref.read(sessionEpochControllerProvider);
            return createApiClient(
              baseUrlOverride: 'http://localhost:3000',
              sessionEpoch: epoch,
            )..httpClientAdapter = backend;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: UncontrolledProviderScope(
            container: container,
            child: ValueListenableBuilder<double>(
              valueListenable: _simulatedKeyboardHeight,
              builder: (context, kbHeight, _) {
                final app = MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.lightTheme,
                  routerConfig: container.read(appRouterProvider),
                  builder: (ctx, child) {
                    if (kbHeight <= 0) return child!;
                    final mq = MediaQuery.of(ctx);
                    return Column(
                      children: [
                        Expanded(
                          child: MediaQuery(
                            data: mq.copyWith(
                              viewInsets: EdgeInsets.zero,
                              padding: mq.padding.copyWith(bottom: 0),
                            ),
                            child: MediaQuery(
                              data: MediaQuery.of(ctx).copyWith(
                                size: Size(
                                  mq.size.width,
                                  mq.size.height - kbHeight,
                                ),
                                viewInsets: const EdgeInsets.only(bottom: 1),
                                padding: mq.padding.copyWith(bottom: 0),
                              ),
                              child: child!,
                            ),
                          ),
                        ),
                        _SimulatedGboardStrip(height: kbHeight),
                      ],
                    );
                  },
                );
                return app;
              },
            ),
          ),
        ),
      );
      await _pumpFrames(tester, 10);

      // ── Honest list badges on Khám phá ──
      // Scroll down to nearby / featured tiles
      final mainScrollFinder = find.byKey(
        const PageStorageKey<String>('home_discover_scroll_view'),
      );
      final mainVerticalScrollable = find
          .descendant(
            of: mainScrollFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('home_place_$_choHaLong2Id')),
        180,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 4);
      expect(find.text('Đã xác minh vị trí'), findsWidgets);
      expect(find.text('Thiếu ảnh & giá'), findsWidgets);
      // Bà Dưỡng (557.1 km away from Hạ Long) is excluded from nearbyPlaces and placed in out-of-region suggestions!
      expect(
        find.byKey(const Key('home_place_$_baDuongId')),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('home_out_of_region_suggestions_section')),
        180,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 4);
      expect(
        find.byKey(const Key('home_suggested_place_$_baDuongId')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_tile_hours_conflict_$_baDuongId')),
        findsOneWidget,
      );

      // Scroll back to top and test BUG-03: Search -> Detail -> Back preserves search sheet & results!
      tester.state<ScrollableState>(mainVerticalScrollable).position.jumpTo(0);
      await _pumpFrames(tester, 4);
      await tester.tap(find.byKey(const Key('home_search_bar')));
      await _pumpFrames(tester, 4);
      await tester.enterText(
        find.byKey(const Key('home_search_sheet_input')),
        'Bảo tàng',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await _pumpFrames(tester, 6);
      expect(
        find.byKey(const Key('home_search_result_$_btqnId')),
        findsOneWidget,
      );

      // Tap search result -> opens PlaceDetailScreen -> tap Back -> search sheet & results STILL OPEN!
      await tester.tap(find.byKey(const Key('home_search_result_$_btqnId')));
      await _pumpFrames(tester, 8);
      expect(find.text('Chi tiết địa điểm'), findsOneWidget);
      await tester.tap(find.byKey(const Key('place_detail_back')));
      await _pumpFrames(tester, 10);
      expect(
        find.byKey(const Key('home_search_sheet_input')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('home_search_result_$_btqnId')),
        findsOneWidget,
      );
      // Close search sheet explicitly
      await tester.tap(find.byKey(const Key('home_search_sheet_close_button')));
      await _pumpFrames(tester, 8);

      // ── BUG-04: Home -> Wandy -> Back returns cleanly to Home ──
      await tester.tap(find.text('Lịch trình Đà Nẵng 3N2Đ'));
      await _pumpFrames(tester, 6);
      expect(find.byKey(const Key('ai_chat_back')), findsOneWidget);
      // BUG-06: 1-tap clear prefilled prompt
      expect(
        find.byKey(const Key('ai_chat_clear_input_button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('ai_chat_clear_input_button')));
      await _pumpFrames(tester, 2);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('ai_chat_input_field')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.byKey(const Key('ai_chat_back')));
      await _pumpFrames(tester, 6);
      expect(find.byKey(const Key('home_search_bar')), findsOneWidget);

      // ── BUG-04 + BUG-05 + BUG-07 + T5: PlaceDetail -> single hours conflict warning -> Hỏi Wandy -> Send -> Open Gboard (>= 250dp!) -> Clear Chat keeps POI -> Back to PlaceDetail ──
      container.read(appRouterProvider).push('/places/$_baDuongId');
      await _pumpFrames(tester, 8);
      // T5: ONLY ONE prominent hours conflict warning (hero duplicate removed!) + 2 direct source buttons
      expect(
        find.byKey(const Key('place_detail_hero_hours_notice')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('place_detail_hours_conflict_box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_conflict_source_0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('place_detail_conflict_source_1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await _pumpFrames(tester, 6);
      expect(
        find.text('Đang hỏi về: Bánh Xèo Bà Dưỡng'),
        findsOneWidget,
      );
      expect(find.text(' · Đà Nẵng'), findsWidgets);
      // T5: Disambiguated "Bỏ chọn" button on active-place banner vs "×" inside typing field
      expect(find.text('Bỏ chọn'), findsOneWidget);

      // Clear prefill in 1 tap and ask "21:15 còn ăn được không?"
      await tester.tap(find.byKey(const Key('ai_chat_clear_input_button')));
      await _pumpFrames(tester, 2);
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        '21:15 còn ăn được không?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);
      // T5: 2 sources grouped under collapsible "Xem 2 nguồn"
      expect(find.text('Xem 2 nguồn'), findsOneWidget);

      // Open Gboard (300dp height on 844dp phone): verify conversation viewport stays >= 300dp (not 85dp!)
      _simulatedKeyboardHeight.value = 300.0;
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Nếu ghé lúc 20:30 thì sao?',
      );
      await _pumpFrames(tester, 6);
      expect(
        find.byKey(const Key('ai_chat_place_suggestions_strip')),
        findsNothing,
      );
      final chatViewportSize = tester.getSize(
        find.byKey(const Key('ai_chat_conversation_viewport')),
      );
      expect(chatViewportSize.height, greaterThanOrEqualTo(300.0));
      await _capturePhonePng(
        tester,
        boundaryKey,
        '05b_wandy_keyboard_open.png',
      );
      _simulatedKeyboardHeight.value = 0.0;
      await _pumpFrames(tester, 4);

      // BUG-07: Tap Xóa cuộc trò chuyện -> messages cleared, active place "Đang hỏi về: Bánh Xèo Bà Dưỡng · Đà Nẵng" PRESERVED!
      await tester.tap(
        find.byKey(const Key('ai_chat_clear_conversation_button')),
      );
      await _pumpFrames(tester, 4);
      expect(
        find.text('Đang hỏi về: Bánh Xèo Bà Dưỡng'),
        findsOneWidget,
      );
      expect(find.text(' · Đà Nẵng'), findsWidgets);
      expect(
        find.byKey(const Key('ai_chat_place_suggestions_strip')),
        findsOneWidget,
      );

      // BUG-04: Tap Back on Wandy -> returns directly to PlaceDetailScreen (Bánh Xèo Bà Dưỡng)!
      await tester.tap(find.byKey(const Key('ai_chat_back')));
      await _pumpFrames(tester, 6);
      expect(find.text('Chi tiết địa điểm'), findsOneWidget);
      expect(find.text('Bánh Xèo Bà Dưỡng'), findsWidgets);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'T3–T7 integration candidate acceptance: Hạ Long nearby <=10km + stale GPS refresh (T3), 3-state photo box + compact frame + honest badges (T4), 360x800 Wandy & PlaceDetail declutter (T5), Preview top summary + double-tap idempotency (T6), and cancel-A/type-B/logout isolation (T7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      // Exact 360x800 logical viewport (720x1600 @ 2.0 DPR)
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      final backend = _SixScreenBackendAdapter();
      final locationService = _StaleThenFreshLocationService();
      var photoLoadMode = 'loading';
      Completer<ImageInfo>? pendingImageCompleter;

      final decodedPhoto = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(photoPng);
        final frame = await codec.getNextFrame();
        return frame.image;
      });

      final container = ProviderContainer(
        overrides: [
          authSocialPortProvider.overrideWithValue(
            SdkAuthSocialPort(
              googleServerClientId: '',
              facebookAppId: '',
              platformOverride: TargetPlatform.android,
            ),
          ),
          locationServiceProvider.overrideWithValue(locationService),
          placeDetailPollIntervalProvider.overrideWithValue(null),
          placePhotoProviderBuilderProvider.overrideWithValue((url) {
            if (photoLoadMode == 'loading') {
              pendingImageCompleter = Completer<ImageInfo>();
              return _ControlledFutureImageProvider(
                keyTag: 'loading_$url',
                futureFactory: () => pendingImageCompleter!.future,
              );
            }
            if (photoLoadMode == 'error') {
              return _ControlledFutureImageProvider(
                keyTag: 'error_$url',
                futureFactory: () =>
                    Future<ImageInfo>.error(StateError('HTTP 503')),
              );
            }
            return MemoryImage(photoPng);
          }),
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(photoPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final epoch = ref.read(sessionEpochControllerProvider);
            return createApiClient(
              baseUrlOverride: 'http://localhost:3000',
              sessionEpoch: epoch,
            )..httpClientAdapter = backend;
          }),
        ],
      );
      addTearDown(() {
        if (pendingImageCompleter != null &&
            !pendingImageCompleter!.isCompleted &&
            decodedPhoto != null) {
          pendingImageCompleter!.complete(ImageInfo(image: decodedPhoto));
        }
        container.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            routerConfig: container.read(appRouterProvider),
          ),
        ),
      );
      await _pumpFrames(tester, 8);

      // ── T7: Slow login A -> cancel -> type account B -> late response of A ignored -> B logs in cleanly ──
      backend.holdLoginCompleter = Completer<void>();
      await tester.enterText(
        find.byKey(const Key('login_email_input')),
        'user.a@gomate.vn',
      );
      await tester.enterText(
        find.byKey(const Key('login_password_input')),
        'wrongpass',
      );
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const Key('login_abort_inflight_button')),
        findsOneWidget,
      );

      // Cancel A while in flight, then start typing B
      await tester.tap(find.byKey(const Key('login_abort_inflight_button')));
      await _pumpFrames(tester, 2);
      await tester.enterText(
        find.byKey(const Key('login_email_input')),
        'user.b@gomate.vn',
      );
      await tester.enterText(
        find.byKey(const Key('login_password_input')),
        'gomate2026',
      );
      await _pumpFrames(tester, 2);

      // Now A's held 401 response arrives late -> B NEVER sees A's error banner!
      backend.holdLoginCompleter!.complete();
      backend.holdLoginCompleter = null;
      await _pumpFrames(tester, 4);
      expect(find.byKey(const Key('login_error_banner')), findsNothing);

      // B logs in cleanly
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await _pumpFrames(tester, 10);

      // ── T3 & T4 on Khám phá ──
      final mainScrollFinder = find.byKey(
        const PageStorageKey<String>('home_discover_scroll_view'),
      );
      expect(mainScrollFinder, findsOneWidget);
      final mainVerticalScrollable = find
          .descendant(
            of: mainScrollFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;

      await tester.scrollUntilVisible(
        find.text('Địa điểm gần bạn'),
        160,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 3);

      // Stale cached GPS -> subtitle is "Theo vị trí lần cuối" + age + "Cập nhật vị trí"
      expect(find.text('Theo vị trí lần cuối'), findsOneWidget);
      expect(
        find.byKey(const Key('home_last_known_location_bar')),
        findsOneWidget,
      );
      expect(find.textContaining('10 phút trước'), findsOneWidget);
      expect(find.text('Cập nhật vị trí'), findsOneWidget);

      // Nearby list at Hạ Long (20.9502, 107.0735): BTQN (~924 m) is BEFORE Chợ Hạ Long II (~1.5 km), and Bà Dưỡng (557.1 km) is NOT in nearby!
      await tester.scrollUntilVisible(
        find.byKey(const Key('home_place_$_btqnId')),
        120,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 2);
      final scrollPosition =
          tester.state<ScrollableState>(mainVerticalScrollable).position;
      final btqnAbsY = scrollPosition.pixels +
          tester.getTopLeft(find.byKey(const Key('home_place_$_btqnId'))).dy;
      expect(find.text('924m'), findsOneWidget);
      expect(find.text('Đã xác minh vị trí & giá'), findsWidgets);
      // T4: Photo currently in `loading` state while BTQN tile is in viewport
      expect(
        find.byKey(const Key('place_tile_${_btqnId}_photo_loading')),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.byKey(const Key('home_place_$_choHaLong2Id')),
        120,
        scrollable: mainVerticalScrollable,
      );
      await _pumpFrames(tester, 3);
      final choAbsY = scrollPosition.pixels +
          tester
              .getTopLeft(find.byKey(const Key('home_place_$_choHaLong2Id')))
              .dy;
      expect(btqnAbsY, lessThan(choAbsY));
      expect(find.text('1.5 km'), findsOneWidget);
      expect(find.byKey(const Key('home_place_$_baDuongId')), findsNothing);
      // T4: Compact missing-photo frame for Chợ Hạ Long II + explicit badge scopes + ZERO fake stars
      expect(
        find.byKey(const Key('place_tile_compact_no_photo_$_choHaLong2Id')),
        findsOneWidget,
      );
      expect(find.text('Đã xác minh vị trí'), findsWidgets);
      expect(find.text('4.8 (42)'), findsNothing);
      expect(find.text('4.5 (19)'), findsNothing);

      // T3: Switch location service to fresh fix -> tap "Cập nhật vị trí" -> subtitle switches to live GPS and distances update!
      photoLoadMode = 'error';
      locationService.returnStale = false;
      await tester.scrollUntilVisible(
        find.byKey(const Key('home_refresh_location_button')),
        -120,
        scrollable: mainVerticalScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('home_refresh_location_button'))),
        alignment: 0.35,
      );
      await _pumpFrames(tester, 2);
      await tester.tap(find.byKey(const Key('home_refresh_location_button')));
      await _pumpFrames(tester, 6);
      expect(find.text('Theo vị trí lần cuối'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('155m'),
        100,
        scrollable: mainVerticalScrollable,
      );
      expect(find.text('155m'), findsOneWidget);

      // T4: Open PlaceDetail for BTQN to verify photo `error` state + `Thử lại` -> `loaded` + attribution
      container.read(appRouterProvider).push('/places/$_btqnId');
      await _pumpFrames(tester, 6);
      expect(
        find.byKey(const Key('place_detail_${_btqnId}_0_photo_error')),
        findsOneWidget,
      );
      expect(find.text('Không tải được ảnh'), findsOneWidget);
      photoLoadMode = 'ok';
      await tester.tap(
        find.byKey(const Key('place_detail_${_btqnId}_0_photo_retry')),
      );
      await _pumpFrames(tester, 6);
      expect(
        find.byKey(const Key('place_detail_${_btqnId}_0_photo_error')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('place_detail_photo_attribution')),
        findsOneWidget,
      );

      // T5 on 360x800: Hỏi Wandy with long POI name ("Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng") + keyboard open -> full name visible, one-handed send works!
      container.read(appRouterProvider).pop();
      await _pumpFrames(tester, 4);
      container.read(appRouterProvider).push('/places/$_chamMuseumId');
      await _pumpFrames(tester, 6);
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await _pumpFrames(tester, 6);
      tester.view.viewInsets = const FakeViewPadding(bottom: 520);
      await _pumpFrames(tester, 4);
      expect(tester.takeException(), isNull);
      expect(
        find.text('Đang hỏi về: Bảo tàng Nghệ thuật Điêu khắc Chăm Đà Nẵng'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('ai_chat_clear_input_button')));
      await _pumpFrames(tester, 2);
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Cho xem ảnh và video',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);
      tester.view.resetViewInsets();
      await _pumpFrames(tester, 4);

      // T6 on 360x800: Open Preview -> Stop 1 ("Tham quan Bảo tàng Quảng Ninh", "09:00 – 09:45", "Chi phí: 100.000đ · Đã xác minh") visible immediately above fold + rapid double-tap Áp dụng writes ONLY ONCE!
      await tester.ensureVisible(find.text('Lập lịch cho chuyến đi'));
      await tester.tap(find.text('Lập lịch cho chuyến đi'));
      await _pumpFrames(tester, 6);
      await tester.tap(find.byKey(const Key('wandy_trip_option_trip-hl-001')));
      await _pumpFrames(tester, 10);

      final stop1Rect =
          tester.getRect(find.text('Tham quan Bảo tàng Quảng Ninh'));
      expect(stop1Rect.bottom, lessThan(800.0));
      expect(find.textContaining('09:45'), findsOneWidget);
      expect(find.textContaining('100.000đ · Đã xác minh'), findsWidgets);

      final beforeSaves = backend.bulkSaveCount;
      await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tap(
        find.byKey(const Key('ai_plan_apply_button')),
        warnIfMissed: false,
      );
      await _pumpFrames(tester, 10);
      expect(backend.bulkSaveCount - beforeSaves, 1);

      // T7: Logout clears session cleanly back to /login
      await container.read(authProvider.notifier).logout();
      await _pumpFrames(tester, 6);
      expect(find.byKey(const Key('login_submit_button')), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
    },
  );
}

class _ControlledFutureImageProvider
    extends ImageProvider<_ControlledFutureImageProvider> {
  final String keyTag;
  final Future<ImageInfo> Function() futureFactory;

  const _ControlledFutureImageProvider({
    required this.keyTag,
    required this.futureFactory,
  });

  @override
  Future<_ControlledFutureImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      Future.value(this);

  @override
  ImageStreamCompleter loadImage(
    _ControlledFutureImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(futureFactory());
  }

  @override
  bool operator ==(Object other) =>
      other is _ControlledFutureImageProvider && other.keyTag == keyTag;

  @override
  int get hashCode => keyTag.hashCode;
}

final ValueNotifier<double> _simulatedKeyboardHeight = ValueNotifier<double>(0);

class _SimulatedGboardStrip extends StatelessWidget {
  final double height;
  const _SimulatedGboardStrip({required this.height});

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
      ['⇧', 'z', 'x', 'c', 'v', 'b', 'n', 'm', '⌫'],
    ];
    return Material(
      color: const Color(0xFFE9EEF4),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Text('Gợi ý', style: TextStyle(fontSize: 12, color: Color(0xFF475569))),
                  Text('20:30', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  Text('gọi quán', style: TextStyle(fontSize: 12, color: Color(0xFF475569))),
                ],
              ),
              for (final row in rows)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final keyLabel in row)
                      Expanded(
                        child: Container(
                          height: 40,
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x18000000),
                                offset: Offset(0, 1),
                                blurRadius: 1,
                              ),
                            ],
                          ),
                            child: keyLabel == '⇧'
                                ? const Icon(
                                    Icons.arrow_upward_rounded,
                                    size: 16,
                                    color: Color(0xFF0F172A),
                                  )
                                : (keyLabel == '⌫'
                                    ? const Icon(
                                        Icons.backspace_outlined,
                                        size: 16,
                                        color: Color(0xFF0F172A),
                                      )
                                    : Text(
                                        keyLabel,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF0F172A),
                                        ),
                                      )),
                        ),
                      ),
                  ],
                ),
              Row(
                children: [
                  Container(
                    height: 38,
                    width: 54,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD6DEE8),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Text('?123', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                  Expanded(
                    child: Container(
                      height: 38,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Text(
                        'Tiếng Việt',
                        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ),
                  ),
                  Container(
                    height: 38,
                    width: 62,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F766E),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(Icons.send_rounded, size: 18, color: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TestHttpOverrides extends HttpOverrides {
  final Uint8List photoPng;
  final Uint8List mapPng;
  _TestHttpOverrides({required this.photoPng, required this.mapPng});

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _StubHttpClient(photoPng: photoPng, mapPng: mapPng);
}
