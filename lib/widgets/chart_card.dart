import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/music_collection.dart';
import '../models/song.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'cover_image.dart';
import 'pressable.dart';
import 'skeleton.dart';

/// One chart inside the toplist browser: a 100px cover, the chart's name and
/// play count, and the three songs currently sitting at the top of the list.
///
/// Showing the songs is what separates a "chart" from a "cover wall" — the
/// 网易云 layout — and it doubles as a shortcut: tapping a row plays that
/// track immediately while tapping the card opens the full list.
class ChartCard extends StatelessWidget {
  static const double height = 124;
  static const double coverSize = 100;

  final MusicCollection item;

  /// Full track list of the chart. Empty until the preview request lands.
  final List<Song> songs;

  /// True while the preview request for this chart is in flight.
  final bool songsLoading;

  /// First card of a group gets a "TOP" badge.
  final bool featured;

  final VoidCallback onTap;
  final ValueChanged<Song> onPlaySong;

  const ChartCard({
    super.key,
    required this.item,
    required this.songs,
    required this.onTap,
    required this.onPlaySong,
    this.songsLoading = false,
    this.featured = false,
  });

  @override
  Widget build(BuildContext context) {
    // The app scales text up to 1.4x; a fixed 124px card would clip. Grow the
    // card with the scaler instead of shrinking the type. Text lines round up
    // to whole pixels during layout, hence the ceil() before adding them up.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    final rowHeight = 19 * scale;
    final content = (20 * scale).ceilToDouble() +
        2 +
        (14 * scale).ceilToDouble() +
        4 +
        rowHeight * 3;
    final cardHeight = math.max(ChartCard.height, content + 27);

    return Pressable(
      onTap: onTap,
      scale: 0.985,
      child: Container(
        height: cardHeight,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoverImage(
              url: item.artwork,
              width: coverSize,
              height: coverSize,
              radius: 12,
            ),
            const SizedBox(width: 12),
            Expanded(child: _details(rowHeight)),
          ],
        ),
      ),
    );
  }

  Widget _details(double rowHeight) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                item.title.isEmpty ? '榜单' : item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  height: 20 / 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.text,
                ),
              ),
            ),
            if (featured) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  'TOP',
                  style: TextStyle(
                    fontSize: 10,
                    height: 13 / 10,
                    fontWeight: FontWeight.w500,
                    color: AppColors.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          item.playCount > 0
              ? '${formatCount(item.playCount)} 次播放'
              : '共 ${songs.length} 首',
          style: TextStyle(fontSize: 11, height: 14 / 11, color: AppColors.text3),
        ),
        const SizedBox(height: 4),
        if (songsLoading)
          const _SongSkeleton()
        else if (songs.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '点击查看完整榜单',
              style: TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          )
        else
          for (var i = 0; i < songs.length && i < 3; i++)
            _songRow(i, songs[i], rowHeight),
      ],
    );
  }

  Widget _songRow(int index, Song song, double height) {
    final first = index == 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onPlaySong(song),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            SizedBox(
              width: 11,
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: first ? AppColors.accent : AppColors.text2,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              flex: 3,
              child: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppColors.text),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: AppColors.text3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Three placeholder rows, sized like real song lines so the card never jumps
/// when the preview arrives.
class _SongSkeleton extends StatelessWidget {
  const _SongSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: SkeletonPulse(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in const [136.0, 112.0, 124.0])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SkeletonBox(width: width, height: 9),
              ),
          ],
        ),
      ),
    );
  }
}
