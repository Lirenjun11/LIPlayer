import 'package:flutter/material.dart';

import '../theme.dart';
import 'pressable.dart';

/// Large page title shared by the browse pages (排行榜 / 歌单广场).
///
/// It lives inside the scroll view, so it rides away with the content and
/// leaves the compact app bar behind — the pattern Apple Music and Spotify
/// both use for their library screens.
class BrowseHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const BrowseHeader({
    super.key,
    required this.title,
    this.subtitle = '',
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 26,
              height: 1.2,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.3,
              color: AppColors.text,
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          ],
        ],
      ),
    );
  }
}

/// Section label inside a browse page ("我的歌单", "全部歌单").
class SectionHead extends StatelessWidget {
  final String title;

  /// Optional right-aligned hint or link text.
  final String? trailing;
  final VoidCallback? onTap;

  const SectionHead({
    super.key,
    required this.title,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 10),
      child: SizedBox(
        height: 20,
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.text,
              ),
            ),
            const Spacer(),
            if (trailing != null)
              Pressable(
                onTap: onTap,
                scale: 0.94,
                child: Container(
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        trailing!,
                        style: TextStyle(
                            fontSize: 11, color: AppColors.text3),
                      ),
                      if (onTap != null)
                        Icon(Icons.chevron_right_rounded,
                            size: 14, color: AppColors.text3),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Filter pill used by the toplist group bar.
class GroupPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const GroupPill({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.95,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppColors.accent : AppColors.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? AppColors.accent : AppColors.border,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w500 : FontWeight.w400,
            color: active ? Colors.white : AppColors.text2,
          ),
        ),
      ),
    );
  }
}
