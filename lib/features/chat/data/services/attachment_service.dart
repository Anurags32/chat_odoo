import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/models/channel_model.dart';

class AttachmentPickResult {
  final List<MessageAttachment> attachments;
  final String? error;

  const AttachmentPickResult({this.attachments = const [], this.error});

  bool get hasError => error != null && error!.isNotEmpty;
  MessageAttachment? get firstOrNull =>
      attachments.isNotEmpty ? attachments.first : null;
}

class AttachmentActionResult {
  final bool success;
  final String? filePath;
  final String? error;

  const AttachmentActionResult({
    required this.success,
    this.filePath,
    this.error,
  });
}

class AttachmentService {
  AttachmentService._();
  static final AttachmentService instance = AttachmentService._();

  /// Upper limit for JSON/base64 attachment uploads to prevent mobile OOM crashes (25 MB).
  static const int maxUploadBytes = 25 * 1024 * 1024;

  static const List<String> supportedDocumentExtensions = [
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'txt',
    'csv',
    'zip',
  ];

  final ImagePicker _imagePicker = ImagePicker();

  // Bounded LRU cache for decoded/downloaded image bytes (prevents per-build base64 decoding)
  final LinkedHashMap<String, Uint8List> _imageBytesCache = LinkedHashMap();
  static const int _maxCachedImages = 60;

  Uint8List? _getCachedImage(String key) {
    final val = _imageBytesCache.remove(key);
    if (val != null) {
      _imageBytesCache[key] = val;
    }
    return val;
  }

  void _putCachedImage(String key, Uint8List bytes) {
    _imageBytesCache.remove(key);
    _imageBytesCache[key] = bytes;
    while (_imageBytesCache.length > _maxCachedImages) {
      _imageBytesCache.remove(_imageBytesCache.keys.first);
    }
  }

  /// Synchronously decode & memoize inline base64 image bytes if available.
  Uint8List? getCachedBase64Image(MessageAttachment attachment) {
    if (attachment.data == null || attachment.data!.isEmpty) return null;
    final key = 'b64_${attachment.id ?? 0}_${attachment.data!.length}_${attachment.data!.hashCode}';
    final cached = _getCachedImage(key);
    if (cached != null) return cached;
    try {
      final clean = attachment.data!.contains(',')
          ? attachment.data!.split(',').last
          : attachment.data!;
      final bytes = base64Decode(clean);
      if (bytes.isEmpty) return null;
      _putCachedImage(key, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Load authenticated image bytes from inline base64, local file, or Odoo `/web/content/<id>`.
  Future<Uint8List?> loadImageBytes(MessageAttachment attachment) async {
    final inline = getCachedBase64Image(attachment);
    if (inline != null) return inline;

    if (attachment.localPath != null && attachment.localPath!.isNotEmpty) {
      final f = File(attachment.localPath!);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        return bytes;
      }
    }

    final url = attachment.resolvedImageUrl;
    if (url == null || url.isEmpty) return null;

    final cached = _getCachedImage(url);
    if (cached != null) return cached;

    try {
      final response = await DioClient.instance.dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
      final contentType =
          response.headers.value('content-type')?.toLowerCase() ?? '';
      if (contentType.contains('text/html')) {
        return null; // Session expired redirect page, do not cache corrupt bytes
      }
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      final bytes = Uint8List.fromList(data);
      _putCachedImage(url, bytes);
      return bytes;
    } catch (e) {
      if (kDebugMode) debugPrint('[AttachmentService] loadImageBytes error: $e');
      return null;
    }
  }

  /// Pick a single image from Gallery or Camera with automatic resizing/compression.
  Future<AttachmentPickResult> pickImageWithResult({
    required ImageSource source,
  }) async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 82,
      );
      if (image == null) return const AttachmentPickResult();

      final bytes = await image.readAsBytes();
      if (bytes.length > maxUploadBytes) {
        return const AttachmentPickResult(
          error: 'Image exceeds the 25 MB maximum upload limit.',
        );
      }

      final filename = image.name.isNotEmpty
          ? image.name
          : 'image_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final ext = _extractExtension(filename);

      return AttachmentPickResult(
        attachments: [
          MessageAttachment(
            filename: filename,
            mimetype: _resolveMimeType(ext.isEmpty ? 'jpg' : ext),
            data: base64Encode(bytes),
            localPath: image.path,
            fileSize: bytes.length,
          ),
        ],
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AttachmentService] pickImage error: $e');
      return AttachmentPickResult(error: 'Could not access image: $e');
    }
  }

  Future<MessageAttachment?> pickImage({required ImageSource source}) async {
    final res = await pickImageWithResult(source: source);
    return res.firstOrNull;
  }

  /// Pick multiple images from gallery.
  Future<AttachmentPickResult> pickMultipleImagesWithResult() async {
    try {
      final List<XFile> images = await _imagePicker.pickMultiImage(
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 82,
      );
      if (images.isEmpty) return const AttachmentPickResult();

      final attachments = <MessageAttachment>[];
      int skipped = 0;
      for (final img in images) {
        final bytes = await img.readAsBytes();
        if (bytes.length > maxUploadBytes) {
          skipped++;
          continue;
        }
        final filename = img.name.isNotEmpty
            ? img.name
            : 'image_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final ext = _extractExtension(filename);
        attachments.add(
          MessageAttachment(
            filename: filename,
            mimetype: _resolveMimeType(ext.isEmpty ? 'jpg' : ext),
            data: base64Encode(bytes),
            localPath: img.path,
            fileSize: bytes.length,
          ),
        );
      }
      return AttachmentPickResult(
        attachments: attachments,
        error: skipped > 0
            ? '$skipped image(s) exceeded the 25 MB upload limit and were skipped.'
            : null,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AttachmentService] pickMultipleImages error: $e');
      }
      return AttachmentPickResult(error: 'Could not select images: $e');
    }
  }

  /// Pick or capture a video with size guard to prevent OOM crashes.
  Future<AttachmentPickResult> pickVideoWithResult({
    required ImageSource source,
  }) async {
    try {
      final XFile? video = await _imagePicker.pickVideo(
        source: source,
        maxDuration: const Duration(minutes: 5),
      );
      if (video == null) return const AttachmentPickResult();

      final file = File(video.path);
      final size = await file.length();
      if (size > maxUploadBytes) {
        return AttachmentPickResult(
          error:
              'Video is ${MessageAttachment.formatBytes(size)}, which exceeds the 25 MB limit. Please record a shorter clip or compress it first.',
        );
      }

      final bytes = await file.readAsBytes();
      final filename = video.name.isNotEmpty
          ? video.name
          : 'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final ext = _extractExtension(filename);

      return AttachmentPickResult(
        attachments: [
          MessageAttachment(
            filename: filename,
            mimetype: _resolveMimeType(ext.isEmpty ? 'mp4' : ext),
            data: base64Encode(bytes),
            localPath: video.path,
            fileSize: bytes.length,
          ),
        ],
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AttachmentService] pickVideo error: $e');
      return AttachmentPickResult(error: 'Could not select video: $e');
    }
  }

  /// Pick supported document (PDF, DOC, DOCX, XLS, XLSX, PPT, PPTX, TXT, CSV, ZIP).
  Future<AttachmentPickResult> pickDocumentWithResult() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: supportedDocumentExtensions,
      );
      if (file == null) return const AttachmentPickResult();

      if (file.path != null) {
        final len = await File(file.path!).length();
        if (len > maxUploadBytes) {
          return AttachmentPickResult(
            error:
                '"${file.name}" (${MessageAttachment.formatBytes(len)}) exceeds the 25 MB maximum upload limit.',
          );
        }
      }

      final Uint8List bytes = file.path != null
          ? await File(file.path!).readAsBytes()
          : await file.xFile.readAsBytes();

      if (bytes.length > maxUploadBytes) {
        return const AttachmentPickResult(
          error: 'Document exceeds the 25 MB maximum upload limit.',
        );
      }

      final ext = (file.extension ?? _extractExtension(file.name)).toLowerCase();
      final mimetype = _resolveMimeType(ext);

      return AttachmentPickResult(
        attachments: [
          MessageAttachment(
            filename: file.name,
            mimetype: mimetype,
            data: base64Encode(bytes),
            localPath: file.path,
            fileSize: bytes.length,
          ),
        ],
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AttachmentService] pickDocument error: $e');
      return AttachmentPickResult(error: 'Could not pick document: $e');
    }
  }

  Future<MessageAttachment?> pickDocument() async {
    final res = await pickDocumentWithResult();
    return res.firstOrNull;
  }

  /// Sanitize server-provided filenames to prevent directory traversal and collisions.
  static String sanitizeFilename(String raw, {int? attachmentId}) {
    final baseName = raw.split(RegExp(r'[/\\]')).last.trim();
    var safe = baseName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    safe = safe.replaceAll(RegExp(r'\.{2,}'), '.');
    if (safe.isEmpty || safe == '.') {
      safe = 'attachment_${DateTime.now().millisecondsSinceEpoch}';
    }
    if (attachmentId != null && attachmentId > 0) {
      return '${attachmentId}_$safe';
    }
    return safe;
  }

  /// Validate downloaded bytes so expired Odoo HTML login redirects are never
  /// saved or cached as corrupted PDF/DOCX/media files.
  static bool looksLikeCorruptedHtmlRedirect(
    Uint8List bytes, {
    required String expectedMime,
    String? responseContentType,
  }) {
    if (expectedMime.contains('html')) return false;
    if (responseContentType != null &&
        responseContentType.toLowerCase().contains('text/html')) {
      return true;
    }
    if (bytes.length >= 15) {
      final prefix = utf8
          .decode(bytes.sublist(0, bytes.length > 64 ? 64 : bytes.length),
              allowMalformed: true)
          .trimLeft()
          .toLowerCase();
      if (prefix.startsWith('<!doctype html') || prefix.startsWith('<html')) {
        return true;
      }
    }
    return false;
  }

  /// Download (or materialize from base64/localPath) an attachment into an isolated
  /// cache directory with progress reporting, cancellation, and corruption checks.
  Future<AttachmentActionResult> downloadAttachment(
    MessageAttachment attachment, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
    bool forceRedownload = false,
  }) async {
    try {
      // 1. Reuse existing local file if freshly captured/picked
      if (!forceRedownload &&
          attachment.localPath != null &&
          attachment.localPath!.isNotEmpty) {
        final localFile = File(attachment.localPath!);
        if (await localFile.exists() && await localFile.length() > 0) {
          onProgress?.call(1.0);
          return AttachmentActionResult(
            success: true,
            filePath: localFile.path,
          );
        }
      }

      final baseDir = await getTemporaryDirectory();
      final cacheDir = Directory('${baseDir.path}/chat_attachments');
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final uniquePrefix = attachment.id ??
          attachment.url?.hashCode.abs() ??
          attachment.data?.hashCode.abs();
      final safeName = sanitizeFilename(
        attachment.filename,
        attachmentId: uniquePrefix,
      );
      final targetFile = File('${cacheDir.path}/$safeName');

      if (!forceRedownload &&
          await targetFile.exists() &&
          await targetFile.length() > 0) {
        onProgress?.call(1.0);
        return AttachmentActionResult(success: true, filePath: targetFile.path);
      }

      // 2. Materialize inline base64 data
      if (attachment.data != null && attachment.data!.isNotEmpty) {
        final cleanBase64 = attachment.data!.contains(',')
            ? attachment.data!.split(',').last
            : attachment.data!;
        final bytes = base64Decode(cleanBase64);
        if (bytes.isEmpty) {
          return const AttachmentActionResult(
            success: false,
            error: 'Attachment data is empty or corrupted.',
          );
        }
        await targetFile.writeAsBytes(bytes, flush: true);
        onProgress?.call(1.0);
        return AttachmentActionResult(success: true, filePath: targetFile.path);
      }

      // 3. Download via authenticated DioClient
      final downloadUrl = attachment.resolvedDownloadUrl;
      if (downloadUrl == null || downloadUrl.isEmpty) {
        return const AttachmentActionResult(
          success: false,
          error: 'Attachment URL is unavailable.',
        );
      }

      final response = await DioClient.instance.dio.get<List<int>>(
        downloadUrl,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: (received, total) {
          if (total > 0) {
            onProgress?.call((received / total).clamp(0.0, 1.0));
          }
        },
      );

      final rawBytes = response.data;
      if (rawBytes == null || rawBytes.isEmpty) {
        return const AttachmentActionResult(
          success: false,
          error: 'Downloaded file is empty.',
        );
      }

      final bytes = Uint8List.fromList(rawBytes);
      final respContentType = response.headers.value('content-type');
      if (looksLikeCorruptedHtmlRedirect(
        bytes,
        expectedMime: attachment.mimetype,
        responseContentType: respContentType,
      )) {
        return const AttachmentActionResult(
          success: false,
          error:
              'Attachment link expired or access denied. Please sign in again.',
        );
      }

      // Atomic write via .part file so interrupted downloads never leave corrupt files
      final partFile = File('${targetFile.path}.part');
      await partFile.writeAsBytes(bytes, flush: true);
      await partFile.rename(targetFile.path);
      onProgress?.call(1.0);

      return AttachmentActionResult(success: true, filePath: targetFile.path);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return const AttachmentActionResult(
          success: false,
          error: 'Download cancelled.',
        );
      }
      return AttachmentActionResult(
        success: false,
        error: ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to download attachment.',
        ),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AttachmentService] downloadAttachment error: $e');
      }
      return AttachmentActionResult(
        success: false,
        error: 'Unable to download attachment: $e',
      );
    }
  }

  /// Download (if needed) and open the attachment with the platform viewer.
  Future<AttachmentActionResult> openAttachmentDetailed(
    MessageAttachment attachment, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final dl = await downloadAttachment(
      attachment,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    if (!dl.success || dl.filePath == null) return dl;

    final openResult = await OpenFilex.open(dl.filePath!);
    if (openResult.type == ResultType.done) {
      return AttachmentActionResult(success: true, filePath: dl.filePath);
    }
    return AttachmentActionResult(
      success: false,
      filePath: dl.filePath,
      error: openResult.message.isNotEmpty
          ? openResult.message
          : 'No installed app can open this file type.',
    );
  }

  Future<bool> openAttachment(MessageAttachment attachment) async {
    final res = await openAttachmentDetailed(attachment);
    return res.success;
  }

  /// Download (if needed) and invoke the native Android/iOS Share sheet.
  Future<AttachmentActionResult> shareAttachment(
    MessageAttachment attachment, {
    void Function(double progress)? onProgress,
  }) async {
    final dl = await downloadAttachment(attachment, onProgress: onProgress);
    if (!dl.success || dl.filePath == null) return dl;

    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(dl.filePath!, mimeType: attachment.mimetype)],
          text: attachment.filename,
        ),
      );
      return AttachmentActionResult(success: true, filePath: dl.filePath);
    } catch (e) {
      return AttachmentActionResult(
        success: false,
        error: 'Unable to share file: $e',
      );
    }
  }

  static String _extractExtension(String filename) {
    final idx = filename.lastIndexOf('.');
    if (idx == -1 || idx == filename.length - 1) return '';
    return filename.substring(idx + 1).toLowerCase();
  }

  static String _resolveMimeType(String ext) {
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'webm':
        return 'video/webm';
      case 'pdf':
        return 'application/pdf';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'txt':
        return 'text/plain';
      case 'csv':
        return 'text/csv';
      case 'zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }
}
