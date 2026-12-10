import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pengelola resolusi aset audio hasil kuis (Lulus vs Belajar Lagi)
/// dengan fallback aman ke `audio/effect.mp3` apabila aset khusus belum tersedia.
class QuizAudioService {
  static const String passSfxAsset = 'audio/quiz_pass.mp3';
  static const String retrySfxAsset = 'audio/quiz_retry.mp3';
  static const String fallbackEffectAsset = 'audio/effect.mp3';

  static final Map<String, bool> _assetPresenceCache = {};

  /// Memilih path aset relatif untuk [AssetSource] berdasarkan status kelulusan.
  static Future<String> resolveOutcomeAsset({required bool passed}) async {
    final preferred = passed ? passSfxAsset : retrySfxAsset;
    if (await _assetExists(preferred)) {
      return preferred;
    }
    return fallbackEffectAsset;
  }

  static Future<bool> _assetExists(String relativeAssetPath) async {
    final cached = _assetPresenceCache[relativeAssetPath];
    if (cached != null) return cached;

    try {
      await rootBundle.load('assets/$relativeAssetPath');
      _assetPresenceCache[relativeAssetPath] = true;
      return true;
    } catch (_) {
      _assetPresenceCache[relativeAssetPath] = false;
      return false;
    }
  }

  /// Memutar efek suara hasil kuis sesuai status [passed] pada [player] yang diberikan.
  static Future<void> playOutcomeSound(
    AudioPlayer player, {
    required bool passed,
  }) async {
    final asset = await resolveOutcomeAsset(passed: passed);
    try {
      await player.play(AssetSource(asset));
    } catch (e) {
      debugPrint('QuizAudioService fallback ke effect.mp3: $e');
      if (asset != fallbackEffectAsset) {
        await player.play(AssetSource(fallbackEffectAsset));
      }
    }
  }

  /// Membersihkan cache deteksi aset (khusus pengujian unit).
  @visibleForTesting
  static void clearCacheForTest() => _assetPresenceCache.clear();
}
