import 'package:dio/dio.dart';
import 'trip_models.dart';

class TripRepository {
  final Dio _dio;

  TripRepository(this._dio);

  /// GET /trips — List my trips
  Future<List<TripModel>> getMyTrips() async {
    final response = await _dio.get('/trips');
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is List) {
      final list = data['data'] as List<dynamic>;
      return list
          .map((item) => TripModel.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// GET /trips/:id — Trip detail with itineraries and members
  Future<TripModel> getTripDetail(String id) async {
    final response = await _dio.get('/trips/$id');
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return TripModel.fromJson(data['data'] as Map<String, dynamic>);
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Invalid trip detail response format',
    );
  }

  /// POST /trips — Create new trip
  Future<TripModel> createTrip(CreateTripRequest request) async {
    final response = await _dio.post('/trips', data: request.toJson());
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return TripModel.fromJson(data['data'] as Map<String, dynamic>);
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to parse created trip',
    );
  }

  /// PUT /trips/:id — Update existing trip
  Future<TripModel> updateTrip(String id, UpdateTripRequest request) async {
    final response = await _dio.put('/trips/$id', data: request.toJson());
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return TripModel.fromJson(data['data'] as Map<String, dynamic>);
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to update trip',
    );
  }

  /// DELETE /trips/:id — Soft delete trip
  Future<void> deleteTrip(String id) async {
    await _dio.delete('/trips/$id');
  }

  /// POST /trips/:id/itinerary — Add itinerary item
  Future<ItineraryItemModel> addItineraryItem(
    String tripId,
    AddItineraryItemRequest request,
  ) async {
    final response = await _dio.post(
      '/trips/$tripId/itinerary',
      data: request.toJson(),
    );
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return ItineraryItemModel.fromJson(
        data['data'] as Map<String, dynamic>,
      );
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to add itinerary item',
    );
  }

  /// DELETE /trips/:id/itinerary/:itemId
  Future<void> deleteItineraryItem(String tripId, String itemId) async {
    await _dio.delete('/trips/$tripId/itinerary/$itemId');
  }

  /// PATCH /trips/:id/itinerary/:itemId — Update time / notes / activity of a stop
  Future<ItineraryItemModel> updateItineraryItem(
    String tripId,
    String itemId, {
    String? activity,
    String? startTime,
    String? endTime,
    String? notes,
  }) async {
    final payload = <String, dynamic>{
      if (activity != null) 'activity': activity,
      if (startTime != null) 'startTime': startTime,
      if (endTime != null) 'endTime': endTime,
      if (notes != null) 'notes': notes,
    };
    final response = await _dio.patch(
      '/trips/$tripId/itinerary/$itemId',
      data: payload,
    );
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return ItineraryItemModel.fromJson(
        data['data'] as Map<String, dynamic>,
      );
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to update itinerary item',
    );
  }

  /// PUT /trips/:id/itinerary/reorder — Persist reordered itinerary sequence (WP-TRIP-01)
  Future<TripModel> reorderItineraryItems(
    String tripId,
    ReorderItineraryRequest request,
  ) async {
    final response = await _dio.put(
      '/trips/$tripId/itinerary/reorder',
      data: request.toJson(),
    );
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return TripModel.fromJson(data['data'] as Map<String, dynamic>);
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to reorder itinerary items',
    );
  }

  /// POST /trips/:id/ai-plan — Generate AI plan preview
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    final payload = options != null
        ? options.toJson()
        : <String, dynamic>{
            if (prompt != null && prompt.isNotEmpty) 'additionalPrompt': prompt,
          };
    final reqId =
        'c4_preview_${tripId}_${DateTime.now().microsecondsSinceEpoch}';
    final response = await _dio.post(
      '/trips/$tripId/ai-plan',
      data: payload,
      // Real LLM planning + transient 503 retry can take 35-65 s. Stay above the
      // NestJS->FastAPI timeout (95 s) so server errors surface cleanly for retry.
      options: Options(
        headers: {'X-Request-Id': reqId},
        sendTimeout: const Duration(seconds: 105),
        receiveTimeout: const Duration(seconds: 105),
      ),
    );
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return AiPlanPreviewModel.fromJson(
        data['data'] as Map<String, dynamic>,
      );
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to parse AI plan preview',
    );
  }

  /// POST /trips/:id/itinerary/bulk — Atomic bulk save itinerary
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    final effectiveKey = idempotencyKey?.trim().isNotEmpty == true
        ? idempotencyKey!.trim()
        : request.clientRequestId?.trim();
    final response = await _dio.post(
      '/trips/$tripId/itinerary/bulk',
      data: request.toJson(),
      options: effectiveKey != null && effectiveKey.isNotEmpty
          ? Options(headers: {'Idempotency-Key': effectiveKey})
          : null,
    );
    final data = response.data;
    if (data is Map<String, dynamic> && data['data'] is Map<String, dynamic>) {
      return TripModel.fromJson(data['data'] as Map<String, dynamic>);
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      error: 'Failed to bulk save itinerary',
    );
  }
}
