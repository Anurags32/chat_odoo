import 'package:dio/dio.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/models/channel_model.dart';

class ChatApiService {
  final DioClient _dioClient;

  ChatApiService({DioClient? dioClient})
    : _dioClient = dioClient ?? DioClient.instance;

  /// Create or get a direct 1-to-1 channel with [partnerId].
  Future<ApiResponse<ChannelResponse>> createChannel({
    required int partnerId,
    int? channelId,
  }) async {
    try {
      final payload = <String, dynamic>{
        'partner_id': partnerId,
        // Backend Odoo controller requires 'channel_id' key to be present;
        // if omitted, it defaults to '' and breaks PostgreSQL domain parsing.
        'channel_id': (channelId != null && channelId > 0) ? channelId : null,
      };

      final response = await _dioClient.post(
        ApiConstants.createChannel,
        data: payload,
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final data = response.data as Map<String, dynamic>;
        if (data['channel'] == null) {
          return ApiResponse.error(
            ApiErrorHandler.extractBodyMessage(data) ??
                'Invalid channel response from server',
            statusCode: response.statusCode,
          );
        }
        final channelResponse = ChannelResponse.fromJson(data);
        return ApiResponse.success(
          channelResponse,
          message: 'Channel loaded successfully',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to open conversation',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to open conversation',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      return ApiResponse.error('An unexpected error occurred: $e');
    }
  }

  /// Send a direct message (text and/or attachments) with optional reply parent ID
  /// and upload progress callback.
  Future<ApiResponse<SendMessageResponse>> sendMessage({
    required int channelId,
    required String body,
    List<MessageAttachment>? attachments,
    int? parentId,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    try {
      final data = <String, dynamic>{
        'channel_id': channelId,
        'body': body,
        if (parentId != null && parentId > 0) 'parent_id': parentId,
      };

      if (attachments != null && attachments.isNotEmpty) {
        data['attachments'] = attachments.map((a) => a.toJson()).toList();
      }

      final response = await _dioClient.post(
        ApiConstants.sendMessage,
        data: data,
        onSendProgress: onSendProgress,
        cancelToken: cancelToken,
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final respData = response.data as Map<String, dynamic>;
        if (respData['success'] == false) {
          return ApiResponse.error(
            ApiErrorHandler.extractBodyMessage(respData) ??
                'Failed to send message',
            statusCode: response.statusCode,
          );
        }
        final sendMessageResponse = SendMessageResponse.fromJson(respData);
        return ApiResponse.success(
          sendMessageResponse,
          message: 'Message sent successfully',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to send message',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to send message',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }
}
