/// Utilitas untuk mengambil ID video dari tautan YouTube maupun Google Drive.
///
/// Contoh yang didukung:
/// - YouTube: `watch?v=VIDEOID`, `youtu.be/VIDEOID`, `embed/VIDEOID`, `shorts/VIDEOID`
/// - Google Drive: `https://drive.google.com/file/d/FILEID/view?...`
class YoutubeLink {
  YoutubeLink._();

  static final RegExp _youtubeIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final RegExp _driveIdPattern = RegExp(r'^[A-Za-z0-9_-]{20,}$');

  /// Mengembalikan `true` bila [id] adalah ID berkas Google Drive.
  static bool isGoogleDriveId(String id) =>
      _driveIdPattern.hasMatch(id.trim());

  /// Mengembalikan ID video (YouTube 11 karakter atau Google Drive >=20 karakter)
  /// atau `null` bila tautan tidak valid.
  static String? extractVideoId(String? url) {
    final raw = url?.trim();
    if (raw == null || raw.isEmpty) return null;

    // ID mentah (bukan URL) juga diterima.
    if (_youtubeIdPattern.hasMatch(raw) || _driveIdPattern.hasMatch(raw)) {
      return raw;
    }

    final uri = Uri.tryParse(raw);
    if (uri == null) return null;

    final host = uri.host.toLowerCase();
    if (host.contains('drive.google.com')) {
      final segments = uri.pathSegments;
      final dIndex = segments.indexOf('d');
      if (dIndex != -1 && dIndex + 1 < segments.length) {
        final candidate = segments[dIndex + 1];
        if (_driveIdPattern.hasMatch(candidate)) return candidate;
      }
      final fromQuery = uri.queryParameters['id'];
      if (fromQuery != null && _driveIdPattern.hasMatch(fromQuery)) {
        return fromQuery;
      }
      return null;
    }

    if (!host.contains('youtube.com') && !host.contains('youtu.be')) {
      return null;
    }

    final fromQuery = uri.queryParameters['v'];
    if (fromQuery != null && _youtubeIdPattern.hasMatch(fromQuery)) {
      return fromQuery;
    }

    for (final segment in uri.pathSegments) {
      if (_youtubeIdPattern.hasMatch(segment)) return segment;
    }

    return null;
  }

  /// Tautan pratinjau Google Drive untuk [fileId].
  static Uri drivePreviewUri(String fileId) =>
      Uri.parse('https://drive.google.com/file/d/$fileId/preview');

  /// Tautan stream MP4 langsung Google Drive untuk pemutar native (`video_player`).
  static Uri driveDirectStreamUri(String fileId) =>
      Uri.parse('https://drive.google.com/uc?export=download&id=$fileId');

  /// Tautan tonton standar YouTube untuk ID tertentu.
  static Uri watchUri(String videoId) =>
      Uri.parse('https://www.youtube.com/watch?v=$videoId');
}
