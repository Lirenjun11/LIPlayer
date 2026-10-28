import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/equalizer_state.dart';
import '../theme.dart';
import '../widgets/mini_player.dart';

/// Ten-band equalizer page. Slider changes are pushed to the native tap as the
/// finger moves, so the effect is audible without releasing the slider.
class EqualizerScreen extends StatelessWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final eq = context.watch<EqualizerState>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: Text(
          '均衡器',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.text,
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded,
              size: 18, color: AppColors.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Switch(
              value: eq.enabled,
              activeThumbColor: AppColors.accent,
              onChanged: (value) => eq.setEnabled(value),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (!eq.supported)
            _notice('均衡器仅在 iOS 端作用于音频，当前平台只保存设置'),
          _presets(eq),
          const SizedBox(height: 14),
          _bandsCard(eq),
          const SizedBox(height: 14),
          _preampCard(eq),
          const SizedBox(height: 18),
          _resetButton(eq),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
    );
  }

  Widget _notice(String text) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.bgCard2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.graphic_eq, size: 16, color: AppColors.text2),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, color: AppColors.text2, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _presets(EqualizerState eq) {
    final custom = eq.presetId == 'custom';
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: kEqPresets.length + (custom ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (custom && index == kEqPresets.length) {
            return _chip('自定义', true, null);
          }
          final preset = kEqPresets[index];
          return _chip(
            preset.label,
            eq.presetId == preset.id,
            () => eq.applyPreset(preset.id),
          );
        },
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.16)
              : AppColors.bgCard2,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.55)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? AppColors.accent : AppColors.text2,
          ),
        ),
      ),
    );
  }

  Widget _bandsCard(EqualizerState eq) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Text('10 段均衡',
                    style: TextStyle(fontSize: 12, color: AppColors.text2)),
                const Spacer(),
                Text(
                  eq.enabled ? '实时生效' : '已关闭',
                  style: TextStyle(
                    fontSize: 11,
                    color: eq.enabled ? AppColors.accent : AppColors.text3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 176,
            child: Row(
              children: List.generate(kEqFrequencies.length, (i) {
                return Expanded(child: _band(eq, i));
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _band(EqualizerState eq, int index) {
    final value = eq.gains[index];
    return Column(
      children: [
        Text(
          value.abs() < 0.05
              ? '0'
              : '${value > 0 ? '+' : ''}${value.toStringAsFixed(0)}',
          style: TextStyle(
            fontSize: 10,
            color: value.abs() < 0.05 ? AppColors.text3 : AppColors.accent,
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: eq.enabled
                    ? AppColors.accent
                    : AppColors.text3,
                inactiveTrackColor: AppColors.border,
                thumbColor: AppColors.text,
                overlayColor: AppColors.accent.withValues(alpha: 0.18),
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: value.clamp(kEqMinGain, kEqMaxGain),
                min: kEqMinGain,
                max: kEqMaxGain,
                onChanged: (v) => eq.setBand(index, v),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _frequencyLabel(kEqFrequencies[index]),
          style: TextStyle(fontSize: 9.5, color: AppColors.text3),
        ),
      ],
    );
  }

  Widget _preampCard(EqualizerState eq) {
    final value = eq.preamp;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Text('前级增益',
              style: TextStyle(fontSize: 12, color: AppColors.text2)),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: AppColors.accent,
                inactiveTrackColor: AppColors.border,
                thumbColor: AppColors.text,
                overlayColor: AppColors.accent.withValues(alpha: 0.18),
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: value.clamp(kEqMinGain, kEqMaxGain),
                min: kEqMinGain,
                max: kEqMaxGain,
                onChanged: (v) => eq.setPreamp(v),
              ),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${value >= 0.05 ? '+' : ''}${value.toStringAsFixed(1)} dB',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _resetButton(EqualizerState eq) {
    return GestureDetector(
      onTap: () => eq.reset(),
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Text(
          '重置为平直',
          style: TextStyle(fontSize: 13, color: AppColors.text2),
        ),
      ),
    );
  }

  static String _frequencyLabel(double hz) {
    if (hz >= 1000) {
      final k = hz / 1000;
      return '${k.toStringAsFixed(k == k.roundToDouble() ? 0 : 1)}k';
    }
    return hz.toStringAsFixed(0);
  }
}
