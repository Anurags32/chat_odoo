import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:glint_audio_pure/glint_audio_pure.dart';

/// Thrown when WAV-to-MP3 conversion fails or produces invalid MPEG audio bytes.
class Mp3ConversionException implements Exception {
  final String message;
  const Mp3ConversionException(this.message);

  @override
  String toString() => 'Mp3ConversionException: $message';
}

/// Output metadata of a verified MPEG-1 Layer III (.mp3) encode operation.
class Mp3ConversionResult {
  final Uint8List mp3Bytes;
  final int sampleRate;
  final int bitrateKbps;
  final int frameCount;

  const Mp3ConversionResult({
    required this.mp3Bytes,
    required this.sampleRate,
    required this.bitrateKbps,
    required this.frameCount,
  });
}

/// Converts uncompressed 16-bit PCM WAV audio recorded from the device
/// microphone into genuine **MPEG-1 Layer III (.mp3)** audio bytes (`audio/mpeg`)
/// without renaming containers or depending on fragile external binaries.
class Mp3AudioConverter {
  Mp3AudioConverter._();

  static const String mp3MimeType = 'audio/mpeg';
  static const int defaultVoiceBitrateKbps = 96;
  static const int defaultSampleRate = 44100;

  /// Valid MPEG-1 Layer III sample rates supported by the encoder.
  static const Set<int> _mpeg1SampleRates = {32000, 44100, 48000};

  /// Encode raw PCM16 WAV bytes into a verified MPEG-1 Layer III `.mp3` stream.
  static Mp3ConversionResult convertWavBytesToMp3(
    Uint8List wavBytes, {
    int bitrateKbps = defaultVoiceBitrateKbps,
  }) {
    if (wavBytes.length < 44) {
      throw const Mp3ConversionException(
        'Recorded audio buffer is empty or truncated.',
      );
    }

    final WavData wav;
    try {
      wav = readWavPcm16(wavBytes);
    } on FormatException catch (e) {
      throw Mp3ConversionException('Invalid PCM WAV input: ${e.message}');
    }

    if (wav.samples.isEmpty || wav.sampleRate <= 0) {
      throw const Mp3ConversionException('Recorded WAV contains no audio frames.');
    }

    var monoPcm = wavToMonoFloat(wav);
    var targetRate = wav.sampleRate;

    // Resample to 44.1 kHz if device hardware recorded at a non-MPEG-1 rate
    // (for example, 16000 Hz or 22050 Hz on certain Android OEM audio HALs).
    if (!_mpeg1SampleRates.contains(targetRate)) {
      monoPcm = _resampleLinear(
        monoPcm,
        fromRate: targetRate,
        toRate: defaultSampleRate,
      );
      targetRate = defaultSampleRate;
    }

    final effectiveBitrate = kMp3Bitrates.contains(bitrateKbps)
        ? bitrateKbps
        : defaultVoiceBitrateKbps;

    final mp3Bytes = mp3EncodeMono(
      monoPcm,
      sampleRate: targetRate,
      bitrate: effectiveBitrate,
    );

    final frameCount = countValidMp3Frames(mp3Bytes);
    if (frameCount <= 0 || !isValidMp3Bytes(mp3Bytes)) {
      throw const Mp3ConversionException(
        'MP3 encoder produced invalid or empty MPEG Layer III bitstream.',
      );
    }

    return Mp3ConversionResult(
      mp3Bytes: mp3Bytes,
      sampleRate: targetRate,
      bitrateKbps: effectiveBitrate,
      frameCount: frameCount,
    );
  }

  /// Convert a recorded WAV file on disk into a genuine `.mp3` file inside a
  /// background isolate so the Flutter UI stays smooth during encoding.
  ///
  /// Always deletes the temporary source WAV file once encoding completes.
  static Future<Mp3ConversionResult> convertWavFileToMp3File({
    required String wavPath,
    required String mp3Path,
    int bitrateKbps = defaultVoiceBitrateKbps,
    bool deleteSourceWav = true,
  }) async {
    final wavFile = File(wavPath);
    if (!await wavFile.exists()) {
      throw const Mp3ConversionException('Recorded WAV file not found.');
    }

    try {
      final wavBytes = await wavFile.readAsBytes();
      final result = await Isolate.run(
        () => convertWavBytesToMp3(wavBytes, bitrateKbps: bitrateKbps),
      );

      final outFile = File(mp3Path);
      await outFile.writeAsBytes(result.mp3Bytes, flush: true);
      return result;
    } finally {
      if (deleteSourceWav) {
        try {
          if (await wavFile.exists()) {
            await wavFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  /// Strictly verifies that [bytes] contain genuine MPEG Layer III audio frames
  /// (either starting directly with MPEG-1/2 Layer III sync `0xFF 0xE0..0xFF`
  /// with Layer bits `01`, or preceded by a valid ID3v2 header).
  ///
  /// Rejects renamed `.m4a` (`ftyp`), `.wav` (`RIFF`), `.ogg` (`OggS`), or HTML.
  static bool isValidMp3Bytes(Uint8List bytes) {
    if (bytes.length < 4) return false;

    // Reject obvious non-MP3 containers explicitly
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return false; // RIFF / WAV
    }
    if (bytes.length >= 8 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return false; // ISO BMFF / M4A / MP4
    }
    if (bytes[0] == 0x4F &&
        bytes[1] == 0x67 &&
        bytes[2] == 0x67 &&
        bytes[3] == 0x53) {
      return false; // OggS
    }

    var offset = 0;
    // Skip optional ID3v2 header ("ID3" + synchsafe size)
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      final tagSize =
          ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      offset = 10 + tagSize;
    }

    if (offset + 4 > bytes.length) return false;
    return _isMpegLayer3HeaderAt(bytes, offset);
  }

  /// Counts sequential valid MPEG-1 Layer III frames in [bytes].
  static int countValidMp3Frames(Uint8List bytes) {
    if (bytes.length < 4) return 0;
    var offset = 0;
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      final tagSize =
          ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      offset = 10 + tagSize;
    }

    var count = 0;
    while (offset + 4 <= bytes.length) {
      if (!_isMpegLayer3HeaderAt(bytes, offset)) break;
      final b2 = bytes[offset + 2];
      final bitrateIdx = (b2 >> 4) & 0x0F;
      final sampleRateIdx = (b2 >> 2) & 0x03;
      final padding = (b2 >> 1) & 0x01;
      if (bitrateIdx <= 0 || bitrateIdx >= 15 || sampleRateIdx >= 3) break;

      const mpeg1Bitrates = [
        0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320,
      ];
      const mpeg1Rates = [44100, 48000, 32000];
      final kbps = mpeg1Bitrates[bitrateIdx];
      final sr = mpeg1Rates[sampleRateIdx];
      final size = (144000 * kbps) ~/ sr + padding;
      if (size <= 0 || offset + size > bytes.length) break;
      count++;
      offset += size;
    }
    return count;
  }

  static bool _isMpegLayer3HeaderAt(Uint8List bytes, int offset) {
    final b0 = bytes[offset];
    final b1 = bytes[offset + 1];
    final b2 = bytes[offset + 2];

    // 11-bit frame sync: 11111111 111xxxxx
    if (b0 != 0xFF || (b1 & 0xE0) != 0xE0) return false;
    // MPEG version bits (bits 4..3): 01 is reserved/invalid; 11 = MPEG-1
    final versionBits = (b1 >> 3) & 0x03;
    if (versionBits == 0x01) return false;
    // Layer bits (bits 2..1): 01 = Layer III (MP3)
    final layerBits = (b1 >> 1) & 0x03;
    if (layerBits != 0x01) return false;
    // Bitrate index 0x0F is invalid; sample rate index 0x03 is reserved
    final bitrateIdx = (b2 >> 4) & 0x0F;
    final sampleRateIdx = (b2 >> 2) & 0x03;
    return bitrateIdx != 0x00 && bitrateIdx != 0x0F && sampleRateIdx != 0x03;
  }

  static Float64List _resampleLinear(
    Float64List input, {
    required int fromRate,
    required int toRate,
  }) {
    if (input.isEmpty || fromRate <= 0 || fromRate == toRate) return input;
    final outLength = ((input.length * toRate) / fromRate).round();
    if (outLength <= 0) return Float64List(0);
    final out = Float64List(outLength);
    final ratio = fromRate / toRate;
    for (var i = 0; i < outLength; i++) {
      final srcPos = i * ratio;
      final idx = srcPos.floor();
      final frac = srcPos - idx;
      if (idx + 1 < input.length) {
        out[i] = input[idx] * (1.0 - frac) + input[idx + 1] * frac;
      } else {
        out[i] = input[input.length - 1];
      }
    }
    return out;
  }
}
