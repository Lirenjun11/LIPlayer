import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/equalizer_service.dart';

/// Band centres in Hz. The native tap uses the same table, so the sliders and
/// the filters always line up.
const List<double> kEqFrequencies = [
  32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000,
];

const double kEqMinGain = -12;
const double kEqMaxGain = 12;

class EqualizerPreset {
  final String id;
  final String label;
  final List<double> gains;

  /// Matching preamp cut. Boosting bands adds level, so each preset trims the
  /// input by roughly its own peak to leave headroom instead of clipping.
  final double preamp;

  const EqualizerPreset(this.id, this.label, this.gains, [this.preamp = 0]);
}

/// Ten-band presets. Values are dB boost/cut per band, low to high.
const List<EqualizerPreset> kEqPresets = [
  EqualizerPreset('flat', '平直', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqualizerPreset('pop', '流行', [-1, 0, 2, 4, 4, 2, 0, -1, -1, -1], -2),
  EqualizerPreset('rock', '摇滚', [5, 4, 2, 0, -1, -1, 1, 3, 4, 5], -3),
  EqualizerPreset('vocal', '人声', [-3, -2, 0, 2, 4, 5, 4, 2, 0, -2], -4),
  EqualizerPreset('bass', '低音增强', [7, 6, 5, 3, 1, 0, 0, 0, 0, 0], -5),
  EqualizerPreset('treble', '高音增强', [0, 0, 0, 0, 1, 2, 4, 5, 6, 7], -4),
  EqualizerPreset('night', '夜间', [-6, -5, -3, -1, 1, 2, 2, 1, -1, -3]),
];

/// Equalizer settings shared by the settings entry and the EQ page.
///
/// Every mutation is pushed to the native tap immediately so dragging a slider
/// is audible while the finger is still down; persistence is debounced because
/// a drag emits dozens of updates per second.
class EqualizerState extends ChangeNotifier {
  static const String _key = 'eq_state_v1';

  final EqualizerService _service = EqualizerService();

  bool enabled = false;
  double preamp = 0;
  List<double> gains = List<double>.filled(kEqFrequencies.length, 0);
  String presetId = 'flat';

  Timer? _saveTimer;

  bool get supported => EqualizerService.isSupported;

  EqualizerPreset get preset => kEqPresets.firstWhere(
        (p) => p.id == presetId,
        orElse: () => kEqPresets.first,
      );

  String get presetLabel => presetId == 'custom' ? '自定义' : preset.label;

  /// Short label for the settings row.
  String get summary => enabled ? presetLabel : '关闭';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        enabled = json['enabled'] == true;
        preamp = _clamp(_asDouble(json['preamp']));
        final saved = json['gains'];
        if (saved is List && saved.length == kEqFrequencies.length) {
          gains = saved.map((e) => _clamp(_asDouble(e))).toList();
        }
        final id = '${json['preset'] ?? 'flat'}';
        presetId = kEqPresets.any((p) => p.id == id) || id == 'custom'
            ? id
            : 'flat';
      } catch (e) {
        debugPrint('[eq] corrupted state, starting fresh: $e');
      }
    }
    notifyListeners();
    unawaited(_push());
  }

  Future<void> setEnabled(bool value) async {
    if (enabled == value) return;
    enabled = value;
    notifyListeners();
    _scheduleSave();
    await _push();
  }

  Future<void> setPreamp(double value) async {
    final next = _clamp(value);
    if (preamp == next) return;
    preamp = next;
    notifyListeners();
    _scheduleSave();
    unawaited(_push());
  }

  /// Moves a single band. The preset label switches to 自定义 as soon as the
  /// curve no longer matches a preset.
  Future<void> setBand(int index, double value) async {
    if (index < 0 || index >= gains.length) return;
    final next = _clamp(value);
    if (gains[index] == next) return;
    gains[index] = next;
    presetId = 'custom';
    notifyListeners();
    _scheduleSave();
    unawaited(_push());
  }

  Future<void> applyPreset(String id) async {
    final target = kEqPresets.firstWhere((p) => p.id == id,
        orElse: () => kEqPresets.first);
    presetId = target.id;
    gains = List<double>.from(target.gains);
    preamp = target.preamp;
    notifyListeners();
    _scheduleSave();
    await _push();
  }

  Future<void> reset() async {
    preamp = 0;
    presetId = 'flat';
    gains = List<double>.filled(kEqFrequencies.length, 0);
    notifyListeners();
    _scheduleSave();
    await _push();
  }

  Future<void> _push() {
    return _service.apply(
      enabled: enabled,
      gains: List<double>.from(gains),
      preamp: preamp,
    );
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'enabled': enabled,
        'preamp': preamp,
        'gains': gains,
        'preset': presetId,
      }),
    );
  }

  static double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value') ?? 0;
  }

  static double _clamp(double value) => value.clamp(kEqMinGain, kEqMaxGain);

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
