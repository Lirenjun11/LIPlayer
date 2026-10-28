import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/music_collection.dart';
import '../services/api_service.dart';
import '../state/app_settings.dart';
import '../state/library_state.dart';
import '../state/player_state.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/app_toast.dart';
import '../widgets/browse_chrome.dart';
import '../widgets/cover_image.dart';
import '../widgets/discover_cards.dart';
import '../widgets/mini_player.dart';
import '../widgets/pressable.dart';
import '../widgets/song_actions.dart';
import 'collection_screen.dart';
import 'manage_playlists_screen.dart';
import 'playlist_detail_screen.dart';

/// The full playlist browser, the counterpart of `ToplistsScreen` for 歌单.
///
/// The discover feed only features a handful of playlists; everything the
/// source offers lives here. The page leads with the listener's own playlists
/// and one editorial pick, then the grid of everything else — a browse page
/// that is only a grid gives the eye nowhere to land.
class SheetsScreen extends StatefulWidget {
  final ApiService api;
  final String platform;

  /// Playlists the caller already holds (the discover preview). Painted on the
  /// first frame so opening the page never flashes a spinner; page 1 is still
  /// fetched because the preview cannot be paged on its own.
  final List<MusicCollection> initialItems;

  const SheetsScreen({
    super.key,
    required this.api,
    required this.platform,
    this.initialItems = const [],
  });

  @override
  State<SheetsScreen> createState() => _SheetsScreenState();
}

class _SheetsScreenState extends State<SheetsScreen> {
  final _controller = ScrollController();

  List<MusicCollection> _items = [];
  int _page = 0;
  bool _end = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _refreshing = false;
  bool _playingFeatured = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _items = List<MusicCollection>.of(widget.initialItems);
    _loading = _items.isEmpty;
    _controller.addListener(_onScroll);
    // A seeded page still needs page 1: paging starts from the server's own
    // offset, not from however many items the feed happened to show.
    _load(reset: true);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  void _loadMore() {
    if (_loading || _loadingMore || _end || _error != null) return;
    _load();
  }

  /// Clears a previous failure and asks for the same page again.
  void _retry() {
    setState(() => _error = null);
    _load();
  }

  /// Reloads from page 1 and starts over at the top of the page.
  Future<void> _refresh() async {
    if (_controller.hasClients) _controller.jumpTo(0);
    await _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    final page = reset ? 1 : _page + 1;
    setState(() {
      _error = null;
      if (reset) {
        _refreshing = true;
        if (_items.isEmpty) _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final result = await widget.api.fetchSheets(widget.platform, page);
      if (!mounted) return;
      // Drop duplicates so a repeated page cannot grow the list forever.
      final known = _items.map((s) => '${s.platform}_${s.id}').toSet();
      final fresh = result.items
          .where((s) => known.add('${s.platform}_${s.id}'))
          .toList();
      final next = reset ? result.items : [..._items, ...fresh];
      setState(() {
        _page = page;
        // Only an empty page proves there is nothing left; a page made of
        // duplicates still means the source has more to give.
        _end = result.isEnd || result.items.isEmpty;
        // Never wipe what is already on screen because one page came back
        // empty; an empty source is the only case that shows the empty state.
        if (next.isNotEmpty) _items = next;
        _loading = false;
      });
      _ensureScrollable();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '加载失败，请稍后重试';
        _loading = false;
      });
      if (_items.isNotEmpty) AppToast.show(context, '加载失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _loadingMore = false;
          _refreshing = false;
        });
      }
    }
  }

  /// A short first page may not fill the viewport, in which case no scroll
  /// happens and the next page would never be requested.
  void _ensureScrollable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (_controller.position.maxScrollExtent <= 0) _loadMore();
    });
  }

  Future<void> _open(MusicCollection item) async {
    AppToast.show(context, '加载歌单...');
    try {
      final platform = item.platform.isEmpty ? widget.platform : item.platform;
      final songs = await widget.api.fetchCollectionDetail(
        'api/external/sheet-detail',
        platform,
        item.id,
        src: item.src,
      );
      if (!mounted) return;
      if (songs.isEmpty) {
        AppToast.show(context, '歌单暂无歌曲');
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CollectionScreen(
            title: item.title.isEmpty ? '歌单' : item.title,
            artwork: item.artwork,
            platform: platform,
            label: '歌单',
            songs: songs,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '歌单加载失败');
    }
  }

  /// Plays the editorial pick without leaving the page — the reason that card
  /// carries a play button at all.
  Future<void> _playFeatured(MusicCollection sheet) async {
    if (_playingFeatured) return;
    setState(() => _playingFeatured = true);
    try {
      final platform =
          sheet.platform.isEmpty ? widget.platform : sheet.platform;
      final songs = await widget.api.fetchCollectionDetail(
        'api/external/sheet-detail',
        platform,
        sheet.id,
        src: sheet.src,
      );
      if (!mounted) return;
      if (songs.isEmpty) {
        AppToast.show(context, '歌单暂无歌曲');
        return;
      }
      context.read<PlayerState>().appendAllAndPlay(songs);
      AppToast.show(context, '已开始播放（${songs.length} 首）');
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '播放失败');
    } finally {
      if (mounted) setState(() => _playingFeatured = false);
    }
  }

  Future<void> _createPlaylist() async {
    final name = await promptPlaylistName(context);
    if (!mounted || name == null || name.trim().isEmpty) return;
    await context.read<LibraryState>().createPlaylist(name);
  }

  String get _subtitle {
    final suffix = widget.platform.isEmpty ? '' : ' · ${widget.platform}';
    return _end ? '共 ${_items.length} 个歌单$suffix' : '精选推荐$suffix';
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild when the palette (light/dark) changes.
    context.watch<AppSettings>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      // Lets the frosted mini player blur the content behind it.
      extendBody: true,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        toolbarHeight: 48,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded,
              size: 18, color: AppColors.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: _refreshing
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: AppColors.text2,
                    ),
                  )
                : Icon(Icons.sync_rounded, size: 20, color: AppColors.text2),
            onPressed: _loading || _refreshing ? null : _refresh,
          ),
        ],
      ),
      body: _body(),
      bottomNavigationBar: const MiniPlayer(),
    );
  }

  Widget _body() {
    final featured = _items.isEmpty ? null : _items.first;
    final rest = _items.length > 1
        ? _items.sublist(1)
        : const <MusicCollection>[];

    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppColors.accent,
      backgroundColor: AppColors.bgCard,
      child: CustomScrollView(
        controller: _controller,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: BrowseHeader(title: '歌单广场', subtitle: _subtitle),
          ),
          SliverToBoxAdapter(child: _myPlaylists()),
          if (_loading && _items.isEmpty)
            const SliverToBoxAdapter(child: SheetSkeleton())
          else if (featured == null)
            SliverToBoxAdapter(child: _emptyState())
          else ...[
            SliverToBoxAdapter(
              child: _FeaturedSheet(
                sheet: featured,
                playing: _playingFeatured,
                onTap: () => _open(featured),
                onPlay: () => _playFeatured(featured),
              ),
            ),
            SliverToBoxAdapter(
              child: SectionHead(
                title: '全部歌单',
                trailing: '${rest.length} 个',
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                  DiscoverStyle.page, 0, DiscoverStyle.page, 0),
              sliver: SheetGridSliver(items: rest, onTap: _open),
            ),
          ],
          SliverToBoxAdapter(child: _footer()),
          // Room for the frosted mini player.
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }

  /// The listener's own playlists plus a create shortcut. Hidden only when the
  /// library has nothing at all and the page is still loading its feed.
  Widget _myPlaylists() {
    final playlists = context.watch<LibraryState>().playlists;
    final shown = playlists.take(4).toList(growable: false);
    // The label sits under a 64px cover and follows the app-wide text scale.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    final rowHeight = 64 + 6 + 15 * scale + 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHead(
          title: '我的歌单',
          trailing: playlists.isEmpty ? null : '管理',
          onTap: playlists.isEmpty
              ? null
              : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ManagePlaylistsScreen(),
                    ),
                  ),
        ),
        SizedBox(
          height: rowHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final playlist in shown)
                _MyPlaylistTile(
                  key: ValueKey(playlist.id),
                  name: playlist.name,
                  artwork:
                      playlist.songs.isEmpty ? '' : playlist.songs.first.artwork,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          PlaylistDetailScreen(playlistId: playlist.id),
                    ),
                  ),
                ),
              _NewPlaylistTile(onTap: _createPlaylist),
            ],
          ),
        ),
      ],
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: 120),
      child: Column(
        children: [
          Icon(Icons.queue_music_rounded, size: 44, color: AppColors.text3),
          const SizedBox(height: 12),
          Text(
            _error ?? '当前平台暂无歌单',
            style: TextStyle(fontSize: 13, color: AppColors.text2),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: () => _load(reset: true), child: const Text('重试')),
          ],
        ],
      ),
    );
  }

  Widget _footer() {
    final String text;
    if (_loadingMore) {
      text = '正在加载更多';
    } else if (_error != null && _items.isNotEmpty) {
      text = '加载失败，点击重试';
    } else if (_end) {
      text = '已经到底啦';
    } else {
      return const SizedBox(height: 24);
    }
    final retry = _error != null && !_loadingMore;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 4),
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: retry ? _retry : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loadingMore) ...[
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: AppColors.accent,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                text,
                style: TextStyle(
                  fontSize: DiscoverStyle.fontCaption,
                  color: AppColors.text3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the listener's own playlists: 64px cover, name underneath.
class _MyPlaylistTile extends StatelessWidget {
  final String name;
  final String artwork;
  final VoidCallback onTap;

  const _MyPlaylistTile({
    super.key,
    required this.name,
    required this.artwork,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Pressable(
        onTap: onTap,
        scale: 0.94,
        child: SizedBox(
          width: 64,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: artwork.isEmpty
                    ? Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.bgCard2,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(Icons.queue_music_rounded,
                            size: 22, color: AppColors.text3),
                      )
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CoverImage(url: artwork),
                      ),
              ),
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 15 / 11,
                  color: AppColors.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Create-playlist shortcut, drawn with a dashed outline so it reads as an
/// empty slot rather than another playlist.
class _NewPlaylistTile extends StatelessWidget {
  final VoidCallback onTap;

  const _NewPlaylistTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.94,
      child: SizedBox(
        width: 64,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CustomPaint(
              foregroundPainter: _DashedBorderPainter(
                color: AppColors.border,
                radius: 12,
              ),
              child: SizedBox(
                width: 64,
                height: 64,
                child: Icon(Icons.add, size: 20, color: AppColors.text3),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '新建',
              style: TextStyle(
                fontSize: 11,
                height: 15 / 11,
                color: AppColors.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
        Radius.circular(radius),
      ));
    const dash = 4.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}

/// Editorial pick: 108px cover, badge, title, play count and a play button
/// that starts the whole list without opening it.
class _FeaturedSheet extends StatelessWidget {
  final MusicCollection sheet;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  const _FeaturedSheet({
    required this.sheet,
    required this.playing,
    required this.onTap,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          DiscoverStyle.page, 4, DiscoverStyle.page, 0),
      child: Pressable(
        onTap: onTap,
        scale: 0.985,
        child: Container(
          height: 132,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              CoverImage(
                url: sheet.artwork,
                width: 108,
                height: 108,
                radius: DiscoverStyle.radiusSheetArt,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        '编辑精选',
                        style: TextStyle(
                          fontSize: 10,
                          height: 14 / 10,
                          fontWeight: FontWeight.w500,
                          color: AppColors.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      sheet.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w500,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _meta(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: AppColors.text3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: playing ? null : onPlay,
                scale: 0.9,
                child: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    shape: BoxShape.circle,
                  ),
                  child: playing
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
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _meta() {
    final parts = <String>[];
    if (sheet.playCount > 0) parts.add('${formatCount(sheet.playCount)} 播放');
    if (sheet.platform.isNotEmpty) parts.add(sheet.platform);
    return parts.isEmpty ? '精选歌单' : parts.join(' · ');
  }
}
