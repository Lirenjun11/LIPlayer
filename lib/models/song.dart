/// A playable track, mirroring the song shape used by the Vue reference page.
class Song {
  final String id;
  final String title;
  final String artist;
  final String album;
  String artwork;
  final String platform;

  /// Raw duration as returned by the API (usually milliseconds).
  final int duration;

  /// Upstream source id (`wy`, `kw`, ...). Multi-source plugins need it echoed
  /// back to `play-url`, otherwise the track cannot be resolved.
  final String source;

  /// Resolved stream URL, populated lazily via the play-url endpoint.
  String? playUrl;

  Song({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.artwork = '',
    required this.platform,
    this.duration = 0,
    this.source = '',
    this.playUrl,
  });

  String get uniqueKey => '${platform}_$id';

  Duration get durationValue {
    if (duration <= 0) return Duration.zero;
    // Parsed values are milliseconds; state saved by older builds may still
    // hold seconds, so anything below the threshold is treated as seconds.
    final ms = duration >= _msThreshold ? duration : duration * 1000;
    return Duration(milliseconds: ms);
  }

  factory Song.fromJson(
    Map<String, dynamic> json, {
    String? platform,
    String? source,
  }) {
    final rawSource = '${json['source'] ?? ''}';
    return Song(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      artist: '${json['artist'] ?? ''}',
      album: '${json['album'] ?? ''}',
      artwork: normalizeUrl('${json['artwork'] ?? json['coverImg'] ?? ''}'),
      platform: platform ?? '${json['platform'] ?? ''}',
      duration: _parseDuration(json),
      source: rawSource.isNotEmpty ? rawSource : (source ?? ''),
    );
  }

  /// Plugins name the length field differently (`duration`, `interval` for
  /// netease, `timelen` for kugou, `length`, `dt`...) and some send `"3:45"`.
  /// Reading only `duration` left those lists showing 0:00 — or, when the
  /// field held seconds, a wild value.
  static int _parseDuration(Map<String, dynamic> json) {
    const keys = [
      'duration',
      'interval',
      'timelen',
      'timeLength',
      'length',
      'dt',
      'songTime',
    ];
    for (final key in keys) {
      final ms = _asMillis(json[key]);
      if (ms > 0) return ms;
    }
    return 0;
  }

  /// Returns milliseconds, or 0 when the value is missing/unparseable.
  static int _asMillis(dynamic value) {
    if (value == null) return 0;
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return 0;
      // "3:45" / "03:45.5" / "1:03:45"
      if (text.contains(':')) {
        final parts = text.split(':');
        var seconds = 0.0;
        for (final part in parts) {
          final chunk = double.tryParse(part.trim());
          if (chunk == null) return 0;
          seconds = seconds * 60 + chunk;
        }
        return (seconds * 1000).round();
      }
      final parsed = double.tryParse(text);
      if (parsed == null) return 0;
      return _normalizeMillis(parsed);
    }
    if (value is num) return _normalizeMillis(value.toDouble());
    return 0;
  }

  /// Values below [_msThreshold] are seconds (a track shorter than ~2h written
  /// in milliseconds is always above it), larger values are already millis.
  static const int _msThreshold = 7200;

  static int _normalizeMillis(double value) {
    if (value <= 0) return 0;
    return value < _msThreshold ? (value * 1000).round() : value.round();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'artwork': artwork,
        'platform': platform,
        'duration': duration,
        'source': source,
      };

  /// Upgrades plain http resource links to https to avoid cleartext blocks.
  static String normalizeUrl(String url) {
    if (url.isEmpty) return '';
    return url.replaceFirst(RegExp(r'^http:'), 'https:');
  }
}
