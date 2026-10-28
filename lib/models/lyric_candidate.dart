import 'lyric_line.dart';

/// One lyric option returned by `/api/external/lyric-candidates`.
class LyricCandidate {
  /// Where the lyric came from: `plugin`, `karaoke`, `rangotec`, `lrclib`, `db`.
  final String from;

  /// Raw provider name (e.g. `lrclib.net`).
  final String source;

  /// DJ / cover / live version — usually not what the user wants.
  final bool derived;

  /// Estimated lyric length matches the track length.
  final bool durationOk;

  /// First few lines, used to tell same-name versions apart.
  final String preview;

  /// True when the lyric carries per-character timing.
  final bool hasVerbatim;

  final List<LyricLine> lines;

  /// Raw LRC text, kept so a manual choice can be persisted.
  final String rawText;

  const LyricCandidate({
    required this.from,
    required this.source,
    required this.derived,
    required this.durationOk,
    required this.preview,
    required this.hasVerbatim,
    required this.lines,
    required this.rawText,
  });

  factory LyricCandidate.fromJson(Map<String, dynamic> json) {
    final rawLrc = '${json['rawLrc'] ?? ''}';
    final verbatim = '${json['verbatimLrc'] ?? ''}';
    final text = rawLrc.trim().isNotEmpty ? rawLrc : verbatim;
    return LyricCandidate(
      from: '${json['from'] ?? ''}',
      source: '${json['source'] ?? ''}',
      derived: json['derived'] == true,
      durationOk: json['durationOk'] != false,
      preview: '${json['preview'] ?? ''}'.replaceAll('\n', ' / '),
      hasVerbatim: verbatim.trim().isNotEmpty,
      lines: parseLrc(text),
      rawText: text,
    );
  }

  String get label {
    final origin = from.isNotEmpty ? from : source;
    return origin.isEmpty ? '未知来源' : origin;
  }
}
