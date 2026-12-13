import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:nspl_odoo/core/theme/app_colors.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';
import 'full_screen_image_viewer.dart';

/// Performance-optimized chat image thumbnail supporting base64, local files,
/// authenticated Odoo `/web/content/<id>` images, and upload progress overlay.
class ImageBubbleWidget extends StatefulWidget {
  final MessageAttachment attachment;
  final bool isMe;
  final double? uploadProgress;

  const ImageBubbleWidget({
    super.key,
    required this.attachment,
    required this.isMe,
    this.uploadProgress,
  });

  @override
  State<ImageBubbleWidget> createState() => _ImageBubbleWidgetState();
}

class _ImageBubbleWidgetState extends State<ImageBubbleWidget> {
  Uint8List? _bytes;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void didUpdateWidget(covariant ImageBubbleWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.id != widget.attachment.id ||
        oldWidget.attachment.url != widget.attachment.url ||
        oldWidget.attachment.accessToken != widget.attachment.accessToken ||
        oldWidget.attachment.data?.length != widget.attachment.data?.length) {
      _loadImage();
    }
  }

  Future<void> _loadImage() async {
    final fast = AttachmentService.instance.getCachedBase64Image(
      widget.attachment,
    );
    if (fast != null) {
      if (mounted) {
        setState(() {
          _bytes = fast;
          _loading = false;
          _failed = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }

    final loaded = await AttachmentService.instance.loadImageBytes(
      widget.attachment,
    );
    if (!mounted) return;
    setState(() {
      _bytes = loaded;
      _loading = false;
      _failed = loaded == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final heroTag =
        'img_${widget.attachment.id ?? widget.attachment.filename}_${widget.attachment.hashCode}';

    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FullScreenImageViewer(
              attachment: widget.attachment,
              preloadedBytes: _bytes,
              heroTag: heroTag,
            ),
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(
            maxWidth: 240,
            maxHeight: 240,
            minWidth: 150,
            minHeight: 140,
          ),
          color: Colors.black12,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_bytes != null)
                Hero(
                  tag: heroTag,
                  child: Image.memory(
                    _bytes!,
                    fit: BoxFit.cover,
                    width: 240,
                    height: 220,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => _buildBrokenState(),
                  ),
                )
              else if (_loading)
                const SizedBox(
                  width: 180,
                  height: 150,
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.primary,
                    ),
                  ),
                )
              else if (_failed)
                _buildBrokenState()
              else
                _buildBrokenState(),

              // Upload progress overlay
              if (widget.uploadProgress != null && widget.uploadProgress! < 1.0)
                Positioned.fill(
                  child: Container(
                    color: Colors.black45,
                    child: Center(
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: CircularProgressIndicator(
                          value: widget.uploadProgress,
                          strokeWidth: 3,
                          color: Colors.white,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrokenState() {
    return InkWell(
      onTap: _loadImage,
      child: Container(
        width: 180,
        height: 140,
        padding: const EdgeInsets.all(16),
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_rounded, color: AppColors.grey, size: 32),
            SizedBox(height: 6),
            Text(
              'Tap to reload image',
              style: TextStyle(fontSize: 12, color: AppColors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
