import 'dart:io';

import 'package:dio/dio.dart';

/// Parsed error details from NestJS `HttpExceptionFilter` responses and Dio
/// transport errors.
class ApiErrorDetails {
  final int? statusCode;
  final String? errorCode;
  final String? message;
  final bool isNetworkError;
  final bool isConnectivityError;
  final int? retryAfterSeconds;
  final String? requestId;

  const ApiErrorDetails({
    this.statusCode,
    this.errorCode,
    this.message,
    this.isNetworkError = false,
    this.isConnectivityError = false,
    this.retryAfterSeconds,
    this.requestId,
  });

  bool get isTransientServerError =>
      statusCode == 502 || statusCode == 503 || statusCode == 504;

  bool get isOfflineOrTransient => isNetworkError || isTransientServerError;

  static bool isExplicitServerEndpointFailure(DioException e) {
    final rawLower = '${e.error ?? ''} ${e.message ?? ''}'.toLowerCase();
    return rawLower.contains('failed host lookup') ||
        rawLower.contains('connection refused') ||
        rawLower.contains('connection reset') ||
        rawLower.contains('handshakeexception') ||
        rawLower.contains('certificate_verify_failed') ||
        rawLower.contains('tlsexception');
  }

  static bool _looksLikeSocketFailure(Object? error) {
    if (error is SocketException || error is HandshakeException) {
      return true;
    }
    if (error == null) return false;
    final text = error.toString().toLowerCase();
    return text.contains('socketexception') ||
        text.contains('failed host lookup') ||
        text.contains('network is unreachable') ||
        text.contains('connection refused') ||
        text.contains('connection reset') ||
        text.contains('software caused connection abort');
  }

  static int? _parsePositiveSeconds(Object? raw) {
    if (raw == null) return null;
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num) {
      final rounded = raw.ceil();
      return rounded > 0 ? rounded : null;
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt > 0 ? asInt : null;
      final asDouble = double.tryParse(trimmed);
      if (asDouble != null) {
        final rounded = asDouble.ceil();
        return rounded > 0 ? rounded : null;
      }
      try {
        final httpDate = HttpDate.parse(trimmed);
        final diff = httpDate.difference(DateTime.now().toUtc()).inSeconds;
        return diff > 0 ? diff : null;
      } catch (_) {
        final isoDate = DateTime.tryParse(trimmed);
        if (isoDate != null) {
          final diff =
              isoDate.toUtc().difference(DateTime.now().toUtc()).inSeconds;
          return diff > 0 ? diff : null;
        }
      }
    }
    return null;
  }

  static int? _extractRetryAfterSeconds(Response<dynamic>? response) {
    if (response == null) return null;
    for (final entry in response.headers.map.entries) {
      if (entry.key.toLowerCase() == 'retry-after') {
        for (final val in entry.value) {
          final parsed = _parsePositiveSeconds(val);
          if (parsed != null) return parsed;
        }
      }
    }

    final data = response.data;
    if (data is Map) {
      const candidateKeys = [
        'retryAfterSeconds',
        'retry_after_seconds',
        'retryAfter',
        'retry_after',
      ];
      for (final key in candidateKeys) {
        final parsed = _parsePositiveSeconds(data[key]);
        if (parsed != null) return parsed;
      }
      final nested = data['data'];
      if (nested is Map) {
        for (final key in candidateKeys) {
          final parsed = _parsePositiveSeconds(nested[key]);
          if (parsed != null) return parsed;
        }
      }
    }
    return null;
  }

  factory ApiErrorDetails.fromDioException(DioException e) {
    final socketFailure =
        e.type == DioExceptionType.unknown && _looksLikeSocketFailure(e.error);
    final isConnectivity = e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        socketFailure;
    final isNetwork = isConnectivity ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout;

    final statusCode = e.response?.statusCode;
    final data = e.response?.data;

    String? errorCode;
    String? message;
    String? requestId = e.response?.headers.value('x-request-id')?.trim();
    if (requestId != null && requestId.isEmpty) {
      requestId = null;
    }
    if (data is Map) {
      final rawCode = data['errorCode'] ?? data['code'];
      if (rawCode is String && rawCode.trim().isNotEmpty) {
        errorCode = rawCode.trim();
      }
      final rawReqId = data['requestId'] ?? data['request_id'];
      if (requestId == null &&
          rawReqId is String &&
          rawReqId.trim().isNotEmpty) {
        requestId = rawReqId.trim();
      }
      final rawMsg = data['message'] ?? data['detail'];
      if (rawMsg is String && rawMsg.trim().isNotEmpty) {
        message = rawMsg.trim();
      } else if (rawMsg is List && rawMsg.isNotEmpty) {
        message = rawMsg.map((item) => item.toString().trim()).join(', ');
      }
    }

    return ApiErrorDetails(
      statusCode: statusCode,
      errorCode: errorCode,
      message: message,
      isNetworkError: isNetwork,
      isConnectivityError: isConnectivity,
      retryAfterSeconds: _extractRetryAfterSeconds(e.response),
      requestId: requestId,
    );
  }
}
