import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Performance-optimized Base64 avatar widget with bounded LRU decoding cache
/// so `base64Decode()` never executes redundantly on every frame/rebuild.
class Base64Avatar extends StatelessWidget {
  final String? base64String;
  final double radius;
  final String fallbackText;
  final Color? backgroundColor;
  final Color? textColor;

  static final LinkedHashMap<String, MemoryImage> _cache = LinkedHashMap();
  static const int _maxCacheEntries = 120;

  const Base64Avatar({
    super.key,
    required this.base64String,
    this.radius = 20,
    this.fallbackText = '?',
    this.backgroundColor,
    this.textColor,
  });

  MemoryImage? _resolveImage() {
    final raw = base64String;
    if (raw == null ||
        raw.isEmpty ||
        raw == 'false' ||
        raw == 'null' ||
        raw.length < 50) {
      return null;
    }

    final key = '${raw.length}_${raw.substring(0, 24)}_${raw.hashCode}';
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
      return existing;
    }

    try {
      var cleanBase64 = raw.trim();
      if (cleanBase64.contains(',')) {
        cleanBase64 = cleanBase64.split(',').last;
      }

      final bytes = base64Decode(cleanBase64);
      if (bytes.length < 8 || !_isValidImageHeader(bytes)) {
        return null;
      }
      final provider = MemoryImage(bytes);
      _cache[key] = provider;
      while (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return provider;
    } catch (_) {
      return null;
    }
  }

  static bool _isValidImageHeader(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // GIF: 47 49 46
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) return true;
    // WEBP: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    // BMP: 42 4D
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;

    return false;
  }

  @override
  Widget build(BuildContext context) {
    final imageProvider = _resolveImage();

    if (imageProvider != null) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: imageProvider,
        backgroundColor: backgroundColor ?? AppColors.primarySubtle,
        onBackgroundImageError: (_, __) {},
      );
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? AppColors.primary,
      child: Text(
        fallbackText.trim().isNotEmpty
            ? fallbackText.trim()[0].toUpperCase()
            : '?',
        style: TextStyle(
          color: textColor ?? Colors.white,
          fontSize: radius * 0.8,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
