import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/music_collection.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'cover_image.dart';
import 'pressable.dart';
import 'skeleton.dart';

/// Geometry shared by the discover cards and their skeleton placeholders, so
/// the two can never drift apart. Values mirror the approved design frame.
class DiscoverStyle {
  /// Horizontal page margin used by every block in the feed.
  static const double page = 16;

  static const double radiusCard = 18; // hero / panels
  static const double radiusArt = 10; // toplist thumbnail
  static const double radiusSheetArt = 14; // playlist cover

  static const double heroHeight = 158;
  static const double rowHeight = 69;

  /// How many playlists the discover feed previews (1 wide card + a 2x2 grid).
  /// The rest live on the dedicated playlist page.
  static const int sheetPreview = 5;

  static const double fontHero = 19;
  static const double fontSection = 15;
  static const double fontBody = 13;
  static const double fontCaption = 11;
}

/// Two-column playlist grid whose cell height is derived from the real column
/// width, so covers stay square no matter how long the title is or how large
/// the app's text scale gets.
///
/// A fixed `childAspectRatio` cannot do that: a one-line title leaves the
/// `Expanded` cover with extra height and stretches the artwork.
class SheetGridSliver extends StatelessWidget {
  static const double _gap = 12;
  static const double _maxTile = 200;

  final List<MusicCollection> items;
  final ValueChanged<MusicCollection> onTap;

  const SheetGridSliver({
    super.key,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    // 7px gap plus two 16px title lines, following the app-wide text scale.
    final textBlock = 7 + 32 * scale;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns =
            math.max(1, (constraints.crossAxisExtent / _maxTile).ceil());
        final tileWidth =
            (constraints.crossAxisExtent - (columns - 1) * _gap) / columns;
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 16,
            crossAxisSpacing: _gap,
            mainAxisExtent: tileWidth + textBlock,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final sheet = items[index];
              return SheetTileCard(
                sheet: sheet,
                onTap: () => onTap(sheet),
              );
            },
            childCount: items.length,
          ),
        );
      },
    );
  }
}

/// One toplist inside a group, kept together with its group name so the row can
/// show the category without a separate section header.
class ToplistEntry {
  final MusicCollection item;
  final String group;

  const ToplistEntry(this.item, this.group);
}

/// The single featured card: blurred artwork as the backdrop, category pill in
/// the top-left corner, title and meta bottom-left, a solid accent play button
/// bottom-right so playback is one tap away.
class HeroCard extends StatelessWidget {
  final MusicCollection item;

  /// Category shown in the top-left pill ("飙升榜", "官方榜", ...).
  final String badge;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final bool loading;

  const HeroCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.onPlay,
    this.badge = '',
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          DiscoverStyle.page, 14, DiscoverStyle.page, 0),
      child: SizedBox(
        height: DiscoverStyle.heroHeight,
        child: Pressable(
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DiscoverStyle.radiusCard),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Blurred cover: the artwork the user is about to open, at a
                // scale where the blur has no visible edges.
                Positioned.fill(
                  child: item.artwork.isEmpty
                      ? DecoratedBox(
                          decoration: BoxDecoration(gradient: kAccentGradient),
                        )
                      : ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: 30,
                            sigmaY: 30,
                            tileMode: TileMode.clamp,
                          ),
                          child: Transform.scale(
                            scale: 1.35,
                            child: CoverImage(url: item.artwork, radius: 0),
                          ),
                        ),
                ),
                // Dark enough on the left for white type, translucent on the
                // right so the artwork's colour still reads.
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xE60A0B10),
                          Color(0xB30A0B10),
                          Color(0x591A0F2E),
                        ],
                        stops: [0.0, 0.52, 1.0],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius:
                            BorderRadius.circular(DiscoverStyle.radiusCard),
                        border: Border.all(color: const Color(0x1FFFFFFF)),
                      ),
                    ),
                  ),
                ),
                if (badge.isNotEmpty || item.platform.isNotEmpty)
                  Positioned(
                    left: 14,
                    top: 12,
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge.isNotEmpty ? badge : item.platform,
                        style: const TextStyle(
                          fontSize: DiscoverStyle.fontCaption,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 14,
                  right: 60,
                  bottom: 14,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.title.isEmpty ? '热门榜单' : item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: DiscoverStyle.fontHero,
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                      ),
                      if (_meta().isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          _meta(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: DiscoverStyle.fontCaption,
                            color: Color(0xB8FFFFFF),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  right: 14,
                  bottom: 14,
                  child: _playButton(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _meta() {
    final parts = <String>[];
    if (item.playCount > 0) parts.add('${formatCount(item.playCount)} 次播放');
    if (item.platform.isNotEmpty) parts.add(item.platform);
    return parts.join(' · ');
  }

  Widget _playButton() {
    return Pressable(
      onTap: loading ? null : onPlay,
      scale: 0.9,
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.accent,
          shape: BoxShape.circle,
        ),
        child: loading
            ? const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: Colors.white,
                ),
              )
            : const Icon(Icons.play_arrow_rounded,
                size: 21, color: Colors.white),
      ),
    );
  }
}

/// Three scannable toplist rows, flush on the page background (no card shell),
/// separated by hairlines: 52px thumbnail, name, play count and category.
class ToplistList extends StatelessWidget {
  final List<ToplistEntry> entries;
  final VoidCallback onTap;

  const ToplistList({
    super.key,
    required this.entries,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final hairline = AppColors.isDark
        ? const Color(0xFF16181F)
        : const Color(0xFFEDEFF5);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: hairline),
            _row(entries[i]),
          ],
        ],
      ),
    );
  }

  Widget _row(ToplistEntry entry) {
    final item = entry.item;
    final meta = <String>[
      if (item.playCount > 0) '${formatCount(item.playCount)} 次播放',
      if (item.platform.isNotEmpty) item.platform,
    ].join(' · ');
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            DiscoverStyle.page, 8, DiscoverStyle.page, 9),
        child: Row(
          children: [
            CoverImage(
              url: item.artwork,
              width: 52,
              height: 52,
              radius: DiscoverStyle.radiusArt,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title.isEmpty ? '排行榜' : item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: AppColors.text,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: DiscoverStyle.fontCaption,
                        color: AppColors.text2,
                      ),
                    ),
                  ],
                  if (entry.group.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      entry.group,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: DiscoverStyle.fontCaption,
                        color: AppColors.text3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 14, color: AppColors.text3),
          ],
        ),
      ),
    );
  }
}

/// First playlist in the feed: a wide row so the section starts much higher up
/// the screen than a grid of square covers would.
class FeaturedSheetCard extends StatelessWidget {
  final MusicCollection sheet;
  final VoidCallback onTap;

  const FeaturedSheetCard({
    super.key,
    required this.sheet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          DiscoverStyle.page, 10, DiscoverStyle.page, 0),
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(DiscoverStyle.radiusCard),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              CoverImage(
                url: sheet.artwork,
                width: 84,
                height: 84,
                radius: DiscoverStyle.radiusSheetArt,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      sheet.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(Icons.headphones, size: 11, color: AppColors.text3),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _subtitle(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: DiscoverStyle.fontCaption,
                              color: AppColors.text3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 14, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }

  String _subtitle() {
    final parts = <String>[];
    if (sheet.playCount > 0) parts.add('${formatCount(sheet.playCount)} 播放');
    if (sheet.platform.isNotEmpty) parts.add(sheet.platform);
    return parts.isEmpty ? '精选歌单' : parts.join(' · ');
  }
}

/// Square playlist tile used from the second item onwards.
class SheetTileCard extends StatelessWidget {
  final MusicCollection sheet;
  final VoidCallback onTap;

  const SheetTileCard({
    super.key,
    required this.sheet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverImage(
                    url: sheet.artwork, radius: DiscoverStyle.radiusSheetArt),
                if (sheet.playCount > 0)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0x8C000000),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.headphones,
                              size: 10, color: Colors.white),
                          const SizedBox(width: 3),
                          Text(
                            formatCount(sheet.playCount),
                            style: const TextStyle(
                                fontSize: 10, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Text(
            sheet.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 16 / 12,
              color: AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

/// Placeholder for the toplist rows: same 69px rows and hairline rhythm so the
/// layout does not jump when the real data arrives.
class ToplistSkeleton extends StatelessWidget {
  const ToplistSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final hairline = AppColors.isDark
        ? const Color(0xFF16181F)
        : const Color(0xFFEDEFF5);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SkeletonPulse(
        child: Column(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: hairline),
              SizedBox(
                height: DiscoverStyle.rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: DiscoverStyle.page),
                  child: Row(
                    children: [
                      const SkeletonBox(
                        width: 52,
                        height: 52,
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          SkeletonBox(width: 92, height: 11),
                          SizedBox(height: 6),
                          SkeletonBox(width: 132, height: 9),
                          SizedBox(height: 6),
                          SkeletonBox(width: 56, height: 9),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Placeholder for the playlist section: one wide row plus a 2-column grid.
class SheetSkeleton extends StatelessWidget {
  const SheetSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          DiscoverStyle.page, 10, DiscoverStyle.page, 0),
      child: SkeletonPulse(
        child: Column(
          children: [
            Container(
              height: 106,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bgCard,
                borderRadius: BorderRadius.circular(DiscoverStyle.radiusCard),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: const [
                  SkeletonBox(
                    width: 84,
                    height: 84,
                    borderRadius: BorderRadius.all(Radius.circular(14)),
                  ),
                  SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SkeletonBox(width: 150, height: 11),
                      SizedBox(height: 8),
                      SkeletonBox(width: 96, height: 9),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _tile()),
                const SizedBox(width: 12),
                Expanded(child: _tile()),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Widget _tile() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        AspectRatio(
          aspectRatio: 1,
          child: SkeletonBox(
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
        ),
        SizedBox(height: 8),
        SkeletonBox(height: 10),
        SizedBox(height: 6),
        SkeletonBox(width: 90, height: 10),
      ],
    );
  }
}
