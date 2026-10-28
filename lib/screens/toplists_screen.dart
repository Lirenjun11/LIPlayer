import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/music_collection.dart';
import '../models/song.dart';
import '../services/api_service.dart';
import '../state/app_settings.dart';
import '../state/player_state.dart';
import '../theme.dart';
import '../widgets/app_toast.dart';
import '../widgets/browse_chrome.dart';
import '../widgets/chart_card.dart';
import '../widgets/mini_player.dart';
import '../widgets/skeleton.dart';
import 'collection_screen.dart';

/// The toplist browser: every chart of the current source, grouped by the
/// platform's own categories, with the top three songs of each one visible.
///
/// A chart that only shows a cover and a name is a cover wall — the rank is
/// what makes it a chart. Each card therefore fetches its own track list once
/// it is about to come into view, batched so a long page does not fire dozens
/// of requests at once.
class ToplistsScreen extends StatefulWidget {
  final ApiService api;
  final String platform;

  /// Toplists the caller already holds (e.g. the discover feed). Used as the
  /// first frame so the page never flashes a spinner; a manual refresh still
  /// re-fetches everything.
  final List<ToplistGroup> initialGroups;

  const ToplistsScreen({
    super.key,
    required this.api,
    required this.platform,
    this.initialGroups = const [],
  });

  @override
  State<ToplistsScreen> createState() => _ToplistsScreenState();
}

class _ToplistsScreenState extends State<ToplistsScreen> {
  /// How many chart previews are fetched per batch. Three covers the first
  /// screen together with the seeded data and keeps the burst small.
  static const int _previewBatch = 3;

  final _controller = ScrollController();

  List<ToplistGroup> _groups = [];
  String _active = '';
  bool _loading = true;
  bool _refreshing = false;
  bool _loadingBatch = false;
  String? _error;

  /// Chart track lists, keyed by `platform_id`.
  final Map<String, List<Song>> _songs = {};
  final Set<String> _pending = {};
  final Set<String> _failed = {};

  @override
  void initState() {
    super.initState();
    _groups = widget.initialGroups
        .where((group) => group.items.isNotEmpty)
        .toList(growable: false);
    _active = _groups.isEmpty ? '' : _groups.first.title;
    _loading = _groups.isEmpty;
    _controller.addListener(_onScroll);
    if (_groups.isEmpty) {
      _load();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _primePreviews();
        _ensureScrollable();
      });
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  static String _key(MusicCollection item) => '${item.platform}_${item.id}';

  List<MusicCollection> get _activeItems {
    for (final group in _groups) {
      if (group.title == _active) return group.items;
    }
    return _groups.isEmpty ? const [] : _groups.first.items;
  }

  int get _totalCharts =>
      _groups.fold(0, (sum, group) => sum + group.items.length);

  void _onScroll() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      _primePreviews();
    }
  }

  // ---- Data ----------------------------------------------------------------

  Future<void> _load() async {
    setState(() {
      if (_groups.isEmpty) _loading = true;
      _error = null;
    });
    try {
      final titles = await widget.api.fetchToplistGroups(widget.platform);
      final groups = await Future.wait(titles.map((title) async {
        try {
          final items =
              await widget.api.fetchToplistGroup(widget.platform, title);
          return ToplistGroup(title: title, items: items);
        } catch (_) {
          return ToplistGroup(title: title);
        }
      }));
      if (!mounted) return;
      final kept = groups.where((g) => g.items.isNotEmpty).toList();
      setState(() {
        _groups = kept;
        _loading = false;
        if (!kept.any((group) => group.title == _active)) {
          _active = kept.isEmpty ? '' : kept.first.title;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_groups.isEmpty) _error = '加载失败，请稍后重试';
      });
    } finally {
      if (mounted) {
        _primePreviews();
        _ensureScrollable();
      }
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _failed.clear();
    });
    try {
      await _load();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<List<Song>> _fetchSongs(MusicCollection item) {
    final platform = item.platform.isEmpty ? widget.platform : item.platform;
    return widget.api.fetchCollectionDetail(
      'api/external/toplist-detail',
      platform,
      item.id,
      src: item.src,
    );
  }

  /// Fetches the next batch of previews for the active group. Already loaded,
  /// in-flight and permanently failed charts are skipped, so scrolling can call
  /// this as often as it likes.
  Future<void> _primePreviews() async {
    if (_loadingBatch) return;
    final pending = _activeItems
        .where((item) {
          final key = _key(item);
          return !_songs.containsKey(key) &&
              !_pending.contains(key) &&
              !_failed.contains(key);
        })
        .take(_previewBatch)
        .toList(growable: false);
    if (pending.isEmpty) return;

    setState(() {
      _loadingBatch = true;
      for (final item in pending) {
        _pending.add(_key(item));
      }
    });
    await Future.wait(pending.map(_fetchPreview));
    if (!mounted) return;
    setState(() => _loadingBatch = false);
  }

  Future<void> _fetchPreview(MusicCollection item) async {
    final key = _key(item);
    try {
      final songs = await _fetchSongs(item);
      if (!mounted) return;
      setState(() {
        _songs[key] = songs;
        _pending.remove(key);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed.add(key);
        _pending.remove(key);
      });
    }
  }

  /// A short group may not fill the viewport, in which case no scroll happens
  /// and the rest of the previews would never be requested.
  void _ensureScrollable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (_controller.position.maxScrollExtent <= 0) _primePreviews();
    });
  }

  void _selectGroup(String title) {
    if (title == _active) return;
    setState(() => _active = title);
    if (_controller.hasClients) _controller.jumpTo(0);
    _primePreviews();
    _ensureScrollable();
  }

  // ---- Actions -------------------------------------------------------------

  Future<void> _openChart(MusicCollection item) async {
    final cached = _songs[_key(item)];
    if (cached != null && cached.isNotEmpty) {
      _pushCollection(item, cached);
      return;
    }
    AppToast.show(context, '加载榜单...');
    try {
      final songs = await _fetchSongs(item);
      if (!mounted) return;
      setState(() => _songs[_key(item)] = songs);
      if (songs.isEmpty) {
        AppToast.show(context, '榜单暂无歌曲');
        return;
      }
      _pushCollection(item, songs);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '榜单加载失败');
    }
  }

  void _pushCollection(MusicCollection item, List<Song> songs) {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectionScreen(
          title: item.title.isEmpty ? '榜单' : item.title,
          artwork: item.artwork,
          platform: item.platform.isEmpty ? widget.platform : item.platform,
          label: '榜单',
          songs: songs,
        ),
      ),
    );
  }

  void _playSong(Song song) {
    context.read<PlayerState>().playNextAndPlay(song);
    AppToast.show(context, '${song.title} 已插到下一首播放');
  }

  // ---- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Rebuild when the palette (light/dark) changes.
    context.watch<AppSettings>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      // Lets the frosted mini player blur the list behind it.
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
            onPressed: _refreshing || _loading ? null : _refresh,
          ),
        ],
      ),
      body: _body(),
      bottomNavigationBar: const MiniPlayer(),
    );
  }

  Widget _body() {
    final items = _activeItems;
    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppColors.accent,
      backgroundColor: AppColors.bgCard,
      child: CustomScrollView(
        controller: _controller,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: BrowseHeader(
              title: '排行榜',
              subtitle: _groups.isEmpty
                  ? widget.platform
                  : '${widget.platform} · ${_groups.length} 个分组 · '
                      '$_totalCharts 个榜单',
            ),
          ),
          if (_loading && _groups.isEmpty)
            const SliverToBoxAdapter(child: _ChartSkeletonList())
          else if (_groups.isEmpty)
            SliverToBoxAdapter(child: _emptyState())
          else ...[
            SliverPersistentHeader(
              pinned: true,
              delegate: _GroupBarDelegate(
                titles: [for (final group in _groups) group.title],
                active: _active,
                onSelect: _selectGroup,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final item = items[index];
                    final key = _key(item);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: ChartCard(
                        item: item,
                        songs: _songs[key] ?? const [],
                        songsLoading: _pending.contains(key),
                        featured: index == 0,
                        onTap: () => _openChart(item),
                        onPlaySong: _playSong,
                      ),
                    );
                  },
                  childCount: items.length,
                ),
              ),
            ),
            SliverToBoxAdapter(child: _footer()),
          ],
          // Room for the frosted mini player.
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }

  Widget _footer() {
    final remaining = _activeItems.any((item) {
      final key = _key(item);
      return !_songs.containsKey(key) && !_failed.contains(key);
    });
    if (!remaining) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      child: Center(
        child: _loadingBatch
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在加载上榜歌曲',
                    style: TextStyle(
                        fontSize: 11, color: AppColors.text3),
                  ),
                ],
              )
            : Text(
                '继续下滑加载更多',
                style: TextStyle(fontSize: 11, color: AppColors.text3),
              ),
      ),
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: 120),
      child: Column(
        children: [
          Icon(Icons.bar_chart_rounded, size: 44, color: AppColors.text3),
          const SizedBox(height: 12),
          Text(
            _error ?? '暂无排行榜',
            style: TextStyle(fontSize: 13, color: AppColors.text2),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ],
      ),
    );
  }
}

/// Horizontally scrolling group filter that stays pinned while the cards
/// scroll underneath it.
class _GroupBarDelegate extends SliverPersistentHeaderDelegate {
  _GroupBarDelegate({
    required this.titles,
    required this.active,
    required this.onSelect,
  });

  final List<String> titles;
  final String active;
  final ValueChanged<String> onSelect;

  static const double _barHeight = 48;

  @override
  double get minExtent => _barHeight;

  @override
  double get maxExtent => _barHeight;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.bg,
        // Only draw the divider once cards are actually sliding underneath.
        border: Border(
          bottom: BorderSide(
            color: overlapsContent ? AppColors.border : Colors.transparent,
          ),
        ),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        itemCount: titles.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final title = titles[index];
          return GroupPill(
            label: title,
            active: title == active,
            onTap: () => onSelect(title),
          );
        },
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _GroupBarDelegate old) =>
      old.active != active || !identical(old.titles, titles);
}

/// First paint: three card-shaped placeholders, so the layout does not jump.
class _ChartSkeletonList extends StatelessWidget {
  const _ChartSkeletonList();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: SkeletonPulse(
        child: Column(
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                height: ChartCard.height,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.bgCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(
                      width: ChartCard.coverSize,
                      height: ChartCard.coverSize,
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 96, height: 12),
                          SizedBox(height: 8),
                          SkeletonBox(width: 68, height: 9),
                          SizedBox(height: 10),
                          SkeletonBox(width: 136, height: 9),
                          SizedBox(height: 6),
                          SkeletonBox(width: 112, height: 9),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
