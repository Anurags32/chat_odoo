import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:nspl_odoo/core/theme/app_colors.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

class FullScreenImageViewer extends StatefulWidget {
  final MessageAttachment attachment;
  final Uint8List? preloadedBytes;
  final String? heroTag;

  const FullScreenImageViewer({
    super.key,
    required this.attachment,
    this.preloadedBytes,
    this.heroTag,
  });

  @override
  State<FullScreenImageViewer> createState() => _FullScreenImageViewerState();
}

class _FullScreenImageViewerState extends State<FullScreenImageViewer> {
  final TransformationController _transformController =
      TransformationController();
  Offset? _doubleTapLocalPosition;
  Uint8List? _bytes;
  bool _isLoading = false;
  bool _isDownloading = false;

  @override
  void initState() {
    super.initState();
    _bytes =
        widget.preloadedBytes ??
        AttachmentService.instance.getCachedBase64Image(widget.attachment);
    if (_bytes == null) {
      _loadBytes();
    }
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  Future<void> _loadBytes() async {
    setState(() => _isLoading = true);
    final loaded = await AttachmentService.instance.loadImageBytes(
      widget.attachment,
    );
    if (!mounted) return;
    setState(() {
      _bytes = loaded;
      _isLoading = false;
    });
  }

  void _handleDoubleTap() {
    if (_transformController.value != Matrix4.identity()) {
      _transformController.value = Matrix4.identity();
      return;
    }
    final pos = _doubleTapLocalPosition;
    const scale = 2.4;
    if (pos != null) {
      final matrix = Matrix4.identity()
        ..translateByDouble(-pos.dx * (scale - 1), -pos.dy * (scale - 1), 0, 1)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
      _transformController.value = matrix;
    } else {
      _transformController.value = Matrix4.diagonal3Values(scale, scale, 1.0);
    }
  }

  Future<void> _downloadImage() async {
    setState(() => _isDownloading = true);
    final result = await AttachmentService.instance.downloadAttachment(
      widget.attachment,
    );
    if (!mounted) return;
    setState(() => _isDownloading = false);

    if (result.success && result.filePath != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloaded ${widget.attachment.filename}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => OpenFilex.open(result.filePath!),
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.error ?? 'Failed to download image'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _shareImage() async {
    final result = await AttachmentService.instance.shareAttachment(
      widget.attachment,
    );
    if (!result.success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.error ?? 'Failed to share image'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (_bytes != null) {
      final img = Image.memory(
        _bytes!,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => _buildErrorState(),
      );
      content = GestureDetector(
        onDoubleTapDown: (details) =>
            _doubleTapLocalPosition = details.localPosition,
        onDoubleTap: _handleDoubleTap,
        child: InteractiveViewer(
          transformationController: _transformController,
          minScale: 0.8,
          maxScale: 5.0,
          child: widget.heroTag != null
              ? Hero(tag: widget.heroTag!, child: img)
              : img,
        ),
      );
    } else if (_isLoading) {
      content = const CircularProgressIndicator(color: AppColors.primary);
    } else {
      content = _buildErrorState();
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.75),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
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
        actions: [
          IconButton(
            icon: const Icon(Icons.share_rounded, color: Colors.white),
            tooltip: 'Share image',
            onPressed: _shareImage,
          ),
          IconButton(
            icon: _isDownloading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.download_rounded, color: Colors.white),
            tooltip: 'Download image',
            onPressed: _isDownloading ? null : _downloadImage,
          ),
        ],
      ),
      body: SafeArea(child: Center(child: content)),
    );
  }

  Widget _buildErrorState() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.broken_image_rounded, size: 64, color: Colors.grey),
        const SizedBox(height: 12),
        const Text(
          'Failed to load image',
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _loadBytes,
          icon: const Icon(Icons.refresh_rounded, color: Colors.white),
          label: const Text('Retry', style: TextStyle(color: Colors.white)),
        ),
      ],
    );
  }
}
