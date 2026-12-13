import 'package:dio/dio.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../chat/domain/models/channel_model.dart';
import '../../domain/models/group_model.dart';

class GroupApiService {
  final DioClient _dioClient;
  final StorageService _storageService;

  GroupApiService({DioClient? dioClient, StorageService? storageService})
    : _dioClient = dioClient ?? DioClient.instance,
      _storageService = storageService ?? StorageService.instance;

  /// Get All Groups (with offline cache fallback)
  Future<ApiResponse<GetAllGroupsResponse>> getAllGroups() async {
    try {
      final response = await _dioClient.get(ApiConstants.getAllGroups);

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final data = response.data as Map<String, dynamic>;
        final groupsResponse = GetAllGroupsResponse.fromJson(data);
        if (data['groups'] is List) {
          await _storageService.cacheGroups(data['groups'] as List);
        }
        return ApiResponse.success(
          groupsResponse,
          message: 'Groups fetched successfully',
          statusCode: response.statusCode,
        );
      } else {
        return await _cachedGroupsFallback(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to fetch groups',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return _cachedGroupsFallback(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to fetch groups',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      return _cachedGroupsFallback('An unexpected error occurred');
    }
  }

  Future<ApiResponse<GetAllGroupsResponse>> _cachedGroupsFallback(
    String errorMsg, {
    int? statusCode,
  }) async {
    final cached = await _storageService.getCachedGroups();
    if (cached != null && cached.isNotEmpty) {
      final groups = cached
          .whereType<Map>()
          .map((g) => GroupModel.fromJson(g.cast<String, dynamic>()))
          .toList();
      return ApiResponse.success(
        GetAllGroupsResponse(
          success: true,
          totalGroups: groups.length,
          groups: groups,
        ),
        message: 'Loaded from offline cache',
      );
    }
    return ApiResponse.error(errorMsg, statusCode: statusCode);
  }

  /// Create Group
  Future<ApiResponse<CreateGroupResponse>> createGroup({
    required String groupName,
    required List<int> partnerIds,
    String? description,
  }) async {
    try {
      final response = await _dioClient.post(
        ApiConstants.createGroup,
        data: {
          'group_name': groupName,
          'partner_ids': partnerIds,
          if (description != null && description.trim().isNotEmpty)
            'description': description.trim(),
        },
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final createGroupResponse = CreateGroupResponse.fromJson(
          response.data as Map<String, dynamic>,
        );
        return ApiResponse.success(
          createGroupResponse,
          message: 'Group created successfully',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to create group',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to create group',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }

  /// Send Group Message with optional reply parent ID & upload progress
  Future<ApiResponse<SendGroupMessageResponse>> sendGroupMessage({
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
        ApiConstants.sendGroupMessage,
        data: data,
        onSendProgress: onSendProgress,
        cancelToken: cancelToken,
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final map = response.data as Map<String, dynamic>;
        if (map['success'] == false) {
          return ApiResponse.error(
            ApiErrorHandler.extractBodyMessage(map) ?? 'Failed to send message',
            statusCode: response.statusCode,
          );
        }
        final sendMessageResponse = SendGroupMessageResponse.fromJson(map);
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
    } catch (_) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }

  /// Get Group Messages
  Future<ApiResponse<GetGroupMessagesResponse>> getGroupMessages({
    required int channelId,
  }) async {
    try {
      final response = await _dioClient.post(
        ApiConstants.getGroupMessages,
        data: {'channel_id': channelId},
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final messagesResponse = GetGroupMessagesResponse.fromJson(
          response.data as Map<String, dynamic>,
        );
        return ApiResponse.success(
          messagesResponse,
          message: 'Messages fetched successfully',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to fetch messages',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to fetch messages',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }

  /// Leave Group
  Future<ApiResponse<LeaveGroupResponse>> leaveGroup({
    required int channelId,
  }) async {
    try {
      final response = await _dioClient.post(
        ApiConstants.leaveGroup,
        data: {'channel_id': channelId},
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final leaveResponse = LeaveGroupResponse.fromJson(
          response.data as Map<String, dynamic>,
        );
        return ApiResponse.success(
          leaveResponse,
          message: leaveResponse.message,
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to leave group',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to leave group',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }
}
