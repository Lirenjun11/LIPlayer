import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge to the native equalizer that ships with the local just_audio fork
/// (`third_party/just_audio/.../JustAudioEqualizer.m`).
///
/// The tap is installed on every `AVPlayerItem`, which only exists on iOS.
/// Windows/Linux play through libmpv and have no such channel, so calls there
/// are skipped instead of throwing.
class EqualizerService {
  static const MethodChannel _channel = MethodChannel('liplayer/equalizer');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Map<String, dynamic>? _pending;
  bool _sending = false;

  /// Pushes settings to the audio engine.
  ///
  /// Slider drags call this on every frame; only the newest payload is kept
  /// while a call is in flight so the platform channel never builds a backlog.
  Future<void> apply({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  }) async {
    if (!isSupported) return;
    _pending = {
      'enabled': enabled,
      'gains': gains,
      'preamp': preamp,
    };
    if (_sending) return;
    _sending = true;
    try {
      while (_pending != null) {
        final payload = _pending!;
        _pending = null;
        await _channel.invokeMethod<void>('apply', payload);
      }
    } on MissingPluginException {
      // Built against a just_audio without the fork: the UI still renders,
      // there is simply nothing to hear.
      debugPrint('[eq] native channel missing');
    } catch (e) {
      debugPrint('[eq] apply failed: $e');
    } finally {
      _sending = false;
    }
  }
}
