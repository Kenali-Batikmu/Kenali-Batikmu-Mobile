import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hasil konversi gambar ke format WebP sebelum disimpan ke lokal atau diunggah ke server.
class WebpConversionResult {
  final Uint8List bytes;
  final bool isWebp;

  const WebpConversionResult({
    required this.bytes,
    required this.isWebp,
  });

  String get extension => isWebp ? 'webp' : 'jpg';
  String get mimeType => isWebp ? 'image/webp' : 'image/jpeg';
}

/// Utilitas konversi gambar ke WebP menggunakan encoder native Android (`Bitmap.CompressFormat.WEBP`),
/// sehingga hemat ruang penyimpanan baik di perangkat maupun Supabase Storage.
class WebpConverter {
  WebpConverter._();

  static const MethodChannel _channel = MethodChannel('batikmu/image_converter');

  /// Memeriksa header biner `RIFF....WEBP` untuk mendeteksi apakah bytes sudah berformat WebP.
  static bool isWebpBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    // "RIFF" (0x52, 0x49, 0x46, 0x46) dan "WEBP" (0x57, 0x45, 0x42, 0x50)
    return bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
  }

  /// Mengonversi bytes gambar (JPEG/PNG/dll) menjadi WebP terkompresi (maks 1080px).
  /// Jika sudah WebP, mengembalikan langsung tanpa kompresi ulang.
  /// Pada platform non-mobile / unit test tanpa native channel, tetap aman mengembalikan bytes asal.
  static Future<WebpConversionResult> convertToWebp(
    Uint8List sourceBytes, {
    int quality = 82,
    int maxDimension = 1080,
  }) async {
    if (sourceBytes.isEmpty) {
      return WebpConversionResult(bytes: sourceBytes, isWebp: false);
    }
    if (isWebpBytes(sourceBytes)) {
      return WebpConversionResult(bytes: sourceBytes, isWebp: true);
    }

    try {
      final encoded = await _channel.invokeMethod<Uint8List>('encodeWebp', {
        'bytes': sourceBytes,
        'quality': quality,
        'maxDimension': maxDimension,
      });
      if (encoded != null && encoded.isNotEmpty && isWebpBytes(encoded)) {
        return WebpConversionResult(bytes: encoded, isWebp: true);
      }
    } on MissingPluginException {
      // Aman untuk desktop / unit test yang tidak menjalankan FlutterActivity Android.
    } catch (e) {
      debugPrint('WebpConverter fallback: $e');
    }

    return WebpConversionResult(bytes: sourceBytes, isWebp: false);
  }
}
