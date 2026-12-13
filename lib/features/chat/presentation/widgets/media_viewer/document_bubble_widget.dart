import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:nspl_odoo/core/theme/app_colors.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

class DocumentBubbleWidget extends StatefulWidget {
  final MessageAttachment attachment;
  final bool isMe;
  final double? uploadProgress;

  const DocumentBubbleWidget({
    super.key,
    required this.attachment,
    required this.isMe,
    this.uploadProgress,
  });

  @override
  State<DocumentBubbleWidget> createState() => _DocumentBubbleWidgetState();
}

class _DocumentBubbleWidgetState extends State<DocumentBubbleWidget> {
  bool _isDownloading = false;
  bool _isDownloaded = false;
  double _downloadProgress = 0.0;
  String? _lastError;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    if (_cancelToken != null && !_cancelToken!.isCancelled) {
      _cancelToken!.cancel('disposed');
    }
    super.dispose();
  }

  IconData _getFileIcon() {
    switch (widget.attachment.extension) {
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'doc':
      case 'docx':
        return Icons.description_rounded;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_rounded;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_rounded;
      case 'zip':
      case 'rar':
        return Icons.folder_zip_rounded;
      case 'txt':
        return Icons.article_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  Color _getIconColor() {
    switch (widget.attachment.extension) {
      case 'pdf':
        return Colors.redAccent;
      case 'doc':
      case 'docx':
        return Colors.blueAccent;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Colors.green;
      case 'ppt':
      case 'pptx':
        return Colors.deepOrangeAccent;
      case 'zip':
      case 'rar':
        return Colors.amber;
      default:
        return AppColors.primary;
    }
  }

  Future<void> _openFile({bool forceRedownload = false}) async {
    _cancelToken = CancelToken();
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
      _lastError = null;
    });
    try {
      final dl = await AttachmentService.instance.downloadAttachment(
        widget.attachment,
        cancelToken: _cancelToken,
        forceRedownload: forceRedownload,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (!mounted) return;
      if (!dl.success || dl.filePath == null) {
        setState(() => _lastError = dl.error ?? 'Failed to download document.');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(dl.error ?? 'Failed to download document'),
            backgroundColor: AppColors.error,
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: () => _openFile(forceRedownload: true),
            ),
          ),
        );
        return;
      }

      setState(() => _isDownloaded = true);
      final openRes = await AttachmentService.instance.openAttachmentDetailed(
        widget.attachment.copyWith(localPath: dl.filePath),
      );
      if (!openRes.success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              openRes.error ?? 'No installed app can preview this file format.',
            ),
            action: SnackBarAction(
              label: 'Share',
              onPressed: _shareFile,
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _downloadProgress = 0.0;
        });
      }
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel('user_cancelled');
  }

  Future<void> _shareFile() async {
    setState(() => _isDownloading = true);
    try {
      final res = await AttachmentService.instance.shareAttachment(
        widget.attachment,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (!res.success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.error ?? 'Could not share document'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final extLabel = widget.attachment.extension.isNotEmpty
        ? widget.attachment.extension.toUpperCase()
        : 'FILE';
    final isUploading =
        widget.uploadProgress != null && widget.uploadProgress! < 1.0;
    final activeProgress = isUploading
        ? widget.uploadProgress!
        : (_isDownloading ? _downloadProgress : null);

    return InkWell(
      onTap: (_isDownloading || isUploading) ? null : _openFile,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 260),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: widget.isMe
              ? Colors.white.withValues(alpha: 0.16)
              : (isDark
                    ? AppColors.darkSurfaceElevated
                    : AppColors.lightSurfaceElevated),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.isMe
                ? Colors.white.withValues(alpha: 0.22)
                : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: _getIconColor().withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: Icon(
                      _getFileIcon(),
                      color: _getIconColor(),
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.attachment.filename,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: widget.isMe
                              ? Colors.white
                              : (isDark
                                    ? AppColors.darkTextPrimary
                                    : AppColors.lightTextPrimary),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: _getIconColor().withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              extLabel,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: widget.isMe
                                    ? Colors.white
                                    : _getIconColor(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              isUploading
                                  ? 'Uploading ${(widget.uploadProgress! * 100).round()}%'
                                  : _isDownloading
                                  ? 'Downloading ${(_downloadProgress * 100).round()}%'
                                  : (_lastError != null
                                        ? 'Tap to retry'
                                        : (_isDownloaded
                                              ? '${widget.attachment.formattedSize.isNotEmpty ? '${widget.attachment.formattedSize} • ' : ''}Ready'
                                              : (widget
                                                        .attachment
                                                        .formattedSize
                                                        .isNotEmpty
                                                    ? widget
                                                          .attachment
                                                          .formattedSize
                                                    : 'Tap to open'))),
                              style: TextStyle(
                                fontSize: 11,
                                color: widget.isMe
                                    ? Colors.white70
                                    : (isDark
                                          ? AppColors.darkTextSecondary
                                          : AppColors.lightTextSecondary),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_isDownloading)
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: widget.isMe ? Colors.white : AppColors.primary,
                    ),
                    tooltip: 'Cancel download',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: _cancelDownload,
                  )
                else if (!isUploading && _lastError != null)
                  IconButton(
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 18,
                      color: widget.isMe ? Colors.amberAccent : AppColors.error,
                    ),
                    tooltip: 'Retry download',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: () => _openFile(forceRedownload: true),
                  )
                else if (!isUploading)
                  IconButton(
                    icon: Icon(
                      Icons.share_outlined,
                      size: 18,
                      color: widget.isMe ? Colors.white70 : AppColors.grey,
                    ),
                    tooltip: 'Share document',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: _shareFile,
                  ),
              ],
            ),
            if (activeProgress != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: activeProgress > 0 ? activeProgress : null,
                  minHeight: 3,
                  backgroundColor: widget.isMe
                      ? Colors.white24
                      : AppColors.primary.withValues(alpha: 0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    widget.isMe ? Colors.white : AppColors.primary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
