import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:nspl_odoo/core/theme/app_colors.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

/// Pre-send preview screen for Images, Videos (with interactive playback), and Documents.
class MediaPreviewDialog extends StatefulWidget {
  final MessageAttachment attachment;
  final Function(String caption, MessageAttachment attachment) onSend;

  const MediaPreviewDialog({
    super.key,
    required this.attachment,
    required this.onSend,
  });

  @override
  State<MediaPreviewDialog> createState() => _MediaPreviewDialogState();
}

class _MediaPreviewDialogState extends State<MediaPreviewDialog> {
  final TextEditingController _captionController = TextEditingController();
  Uint8List? _imageBytes;
  VideoPlayerController? _videoController;

  @override
  void initState() {
    super.initState();
    if (widget.attachment.isImage) {
      _imageBytes = AttachmentService.instance.getCachedBase64Image(
        widget.attachment,
      );
    } else if (widget.attachment.isVideo &&
        widget.attachment.localPath != null &&
        widget.attachment.localPath!.isNotEmpty) {
      _initVideoPreview(widget.attachment.localPath!);
    }
  }

  Future<void> _initVideoPreview(String path) async {
    try {
      final ctrl = VideoPlayerController.file(File(path));
      await ctrl.initialize();
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() => _videoController = ctrl);
      } else {
        ctrl.dispose();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _captionController.dispose();
    super.dispose();
  }

  void _send() {
    _videoController?.pause();
    widget.onSend(_captionController.text.trim(), widget.attachment);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final vc = _videoController;
    final hasVideo = vc != null && vc.value.isInitialized;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.attachment.filename,
              style: const TextStyle(color: Colors.white, fontSize: 15),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (widget.attachment.formattedSize.isNotEmpty)
              Text(
                widget.attachment.formattedSize,
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: _imageBytes != null
                  ? InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4.0,
                      child: Image.memory(_imageBytes!, fit: BoxFit.contain),
                    )
                  : hasVideo
                  ? GestureDetector(
                      onTap: () {
                        if (vc.value.isPlaying) {
                          vc.pause();
                        } else {
                          vc.play();
                        }
                      },
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          AspectRatio(
                            aspectRatio: vc.value.aspectRatio > 0
                                ? vc.value.aspectRatio
                                : 16 / 9,
                            child: VideoPlayer(vc),
                          ),
                          if (!vc.value.isPlaying)
                            Container(
                              width: 60,
                              height: 60,
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 36,
                              ),
                            ),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          widget.attachment.isVideo
                              ? Icons.videocam_rounded
                              : Icons.insert_drive_file_rounded,
                          size: 68,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            widget.attachment.filename,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.attachment.formattedSize,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
            ),
          ),

          // Bottom Caption & Send Input
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: Colors.black87,
            child: SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Colors.white12,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: TextField(
                        controller: _captionController,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                        ),
                        maxLines: 3,
                        minLines: 1,
                        decoration: const InputDecoration(
                          hintText: 'Add a caption...',
                          hintStyle: TextStyle(color: Colors.white60),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          fillColor: Colors.transparent,
                          filled: false,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FloatingActionButton.small(
                    heroTag: 'media_preview_send_btn',
                    onPressed: _send,
                    backgroundColor: AppColors.primary,
                    child: const Icon(Icons.send_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
