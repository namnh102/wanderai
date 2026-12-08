import 'package:dio/dio.dart';
import 'chat_models.dart';

/// Repository for AI Chat communicating through NestJS AI Proxy.
class ChatRepository {
  final Dio _dio;

  ChatRepository(this._dio);

  /// Send message to Wandy via NestJS `/ai/chat` proxy.
  /// Stay above NestJS->FastAPI AI_CHAT_TIMEOUT_MS (90s) so upstream status codes surface cleanly.
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    final response = await _dio.post(
      '/ai/chat',
      data: request.toJson(),
      options: Options(
        sendTimeout: const Duration(seconds: 105),
        receiveTimeout: const Duration(seconds: 105),
      ),
    );

    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] != null) {
      return ChatResponse.fromJson(data['data'] as Map<String, dynamic>);
    }

    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      type: DioExceptionType.badResponse,
      error: 'Invalid response format from AI service',
    );
  }

  /// Clear server-side chat history for [sessionId] via NestJS `DELETE /ai/chat/:sessionId`.
  Future<void> clearSession(String sessionId) async {
    final trimmed = sessionId.trim();
    if (trimmed.isEmpty) return;
    await _dio.delete(
      '/ai/chat/${Uri.encodeComponent(trimmed)}',
      options: Options(
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
  }

  /// Confirm a stop reminder proposal card against live Backend schedule state
  /// (`POST /ai/chat/stop-proposals/confirm`).
  Future<Map<String, dynamic>?> confirmStopReminderProposal({
    required String tripId,
    required String itemId,
    required int leadMinutes,
    String offsetDirection = 'BEFORE_START',
    String? snapshotApprovedStartTime,
    String? snapshotApprovedEndTime,
  }) async {
    final response = await _dio.post(
      '/ai/chat/stop-proposals/confirm',
      data: <String, dynamic>{
        'trip_id': tripId,
        'item_id': itemId,
        'lead_minutes': leadMinutes,
        'offset_direction': offsetDirection,
        if (snapshotApprovedStartTime != null &&
            snapshotApprovedStartTime.trim().isNotEmpty)
          'snapshot_approved_start_time': snapshotApprovedStartTime.trim(),
        if (snapshotApprovedEndTime != null &&
            snapshotApprovedEndTime.trim().isNotEmpty)
          'snapshot_approved_end_time': snapshotApprovedEndTime.trim(),
      },
      options: Options(
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
      ),
    );
    final raw = response.data;
    if (raw is Map<String, dynamic>) {
      final inner = raw['data'];
      if (inner is Map<String, dynamic>) return inner;
      return raw;
    }
    return null;
  }
}
