import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_collection.dart';
import '../models/music_platform.dart';
import '../models/song.dart';
import '../services/api_service.dart';
import '../state/library_state.dart';
import '../state/player_state.dart';
import '../state/app_settings.dart';
import '../theme.dart';
import '../widgets/app_toast.dart';
import '../widgets/cover_image.dart';
import '../widgets/discover_cards.dart';
import '../widgets/platform_picker.dart';
import '../widgets/pressable.dart';
import '../widgets/song_actions.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/song_tile.dart';
import 'collection_screen.dart';
import 'daily_recommend_screen.dart';
import 'favorites_screen.dart';
import 'full_player_screen.dart';
import 'manage_playlists_screen.dart';
import 'playlist_detail_screen.dart';
import 'recent_plays_screen.dart';
import 'settings_screen.dart';
import 'sheets_screen.dart';
import 'toplists_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchListController = ScrollController();
  Timer? _searchDebounce;

  static const String _platformKey = 'music_player_platform';
  static const String _platformsCacheKey = 'music_platforms_cache';

  String _discoveryCacheKey(String platform) => 'discovery_cache_$platform';

  int _tab = 0;
  int _mineSection = 0;
  int _recommendLimit = DailyRecommendScreen.defaultLimit;
  bool _searchOpen = false;

  /// True while the hero card's inline play button is fetching the toplist.
  bool _heroLoading = false;

  List<MusicPlatform> _platforms = [];
  String _currentPlatform = '';

  List<ToplistGroup> _toplistGroups = [];
  bool _loadingToplists = false;

  List<MusicCollection> _sheets = [];
  bool _loadingSheets = false;

  List<Song> _searchResults = [];
  bool _searching = false;
  bool _searchEnd = false;
  int _searchPage = 1;

  bool _discoveryStarted = false;

  late final PlayerState _player;

  @override
  void initState() {
    super.initState();
    _player = context.read<PlayerState>();
    _player.onError = (msg) {
      if (!mounted) return;
      AppToast.show(context, msg);
    };
    // Playback may move to another source when the current one dies.
    _player.onPlatformChanged = (platform) {
      if (!mounted || platform.isEmpty || platform == _currentPlatform) return;
      setState(() {
        _currentPlatform = platform;
        _toplistGroups = [];
        _sheets = [];
      });
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_platformKey, platform));
      _loadDiscovery();
    };
    _searchListController.addListener(_onSearchScroll);
    _refreshRecommendLimit();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Paint the last known content first, then refresh in the background.
      await _restoreCachedState();
      if (mounted) _initDiscovery();
    });
  }

  /// Restores the platform list and the discover feed from disk so a cold
  /// start shows content immediately instead of waiting for the network.
  Future<void> _restoreCachedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPlatform = prefs.getString(_platformKey) ?? '';

      final rawPlatforms = prefs.getString(_platformsCacheKey);
      if (rawPlatforms != null && rawPlatforms.isNotEmpty) {
        final list = (jsonDecode(rawPlatforms) as List)
            .whereType<Map<String, dynamic>>()
            .map(MusicPlatform.fromJson)
            .toList();
        if (list.isNotEmpty && mounted) {
          setState(() {
            _platforms = list;
            if (_currentPlatform.isEmpty) {
              _currentPlatform = list.any((p) => p.platform == savedPlatform)
                  ? savedPlatform
                  : list.first.platform;
            }
          });
        }
      } else if (savedPlatform.isNotEmpty && mounted) {
        setState(() => _currentPlatform = savedPlatform);
      }

      final rawDiscovery =
          prefs.getString(_discoveryCacheKey(_currentPlatform));
      if (rawDiscovery == null || rawDiscovery.isEmpty) return;
      final map = jsonDecode(rawDiscovery) as Map<String, dynamic>;
      final groups = (map['toplists'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((g) => ToplistGroup(
                title: '${g['title'] ?? ''}',
                items: (g['items'] as List? ?? const [])
                    .whereType<Map<String, dynamic>>()
                    .map((e) => MusicCollection.fromJson(
                          e,
                          platform: _currentPlatform,
                        ))
                    .toList(),
              ))
          .toList();
      final sheets = (map['sheets'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((e) => MusicCollection.fromJson(e, platform: _currentPlatform))
          // Older caches hold up to 30 entries; the feed now previews a few.
          .take(DiscoverStyle.sheetPreview)
          .toList();
      if (!mounted) return;
      if (groups.isNotEmpty || sheets.isNotEmpty) {
        setState(() {
          if (groups.isNotEmpty) _toplistGroups = groups;
          if (sheets.isNotEmpty) _sheets = sheets;
        });
      }
    } catch (_) {}
  }

  Future<void> _saveDiscoveryCache() async {
    if (_currentPlatform.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _discoveryCacheKey(_currentPlatform),
        jsonEncode({
          'toplists': _toplistGroups
              .map((g) => {
                    'title': g.title,
                    'items': g.items.map((c) => c.toJson()).toList(),
                  })
              .toList(),
          'sheets': _sheets
              .take(DiscoverStyle.sheetPreview)
              .map((c) => c.toJson())
              .toList(),
          'ts': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  Future<void> _refreshRecommendLimit() async {
    final value = await DailyRecommendScreen.loadLimit();
    if (!mounted || value == _recommendLimit) return;
    setState(() => _recommendLimit = value);
  }

  /// Infinite scroll for search results.
  void _onSearchScroll() {
    if (!_searchListController.hasClients) return;
    final position = _searchListController.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _loadMoreSearch();
    }
  }

  void _loadMoreSearch() {
    if (_searching || _searchEnd || _searchResults.isEmpty) return;
    _search(more: true);
  }

  void _ensureSearchScrollable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_searchListController.hasClients) return;
      if (_searchListController.position.maxScrollExtent <= 0) {
        _loadMoreSearch();
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchListController
      ..removeListener(_onSearchScroll)
      ..dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _player.onError = null;
    _player.onPlatformChanged = null;
    super.dispose();
  }

  ApiService get _api => context.read<ApiService>();

  // ---- Data ----------------------------------------------------------------

  Future<void> _initDiscovery() async {
    if (_discoveryStarted) return;
    _discoveryStarted = true;
    try {
      final platforms = await _api.fetchPlatforms();
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_platformKey) ?? '';
      setState(() {
        _platforms = platforms;
        // Restore the platform picked last time when it is still available.
        if (platforms.any((p) => p.platform == saved)) {
          _currentPlatform = saved;
        } else {
          _currentPlatform =
              platforms.isNotEmpty ? platforms.first.platform : '';
        }
      });
      if (_currentPlatform.isNotEmpty) {
        await prefs.setString(_platformKey, _currentPlatform);
      }
      // Cache the platform list so the next cold start is instant.
      await prefs.setString(
        _platformsCacheKey,
        jsonEncode(platforms.map((p) => p.toJson()).toList()),
      );
      await _loadDiscovery();
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _loadDiscovery() async {
    if (_currentPlatform.isEmpty) return;
    await Future.wait([_loadToplists(), _loadSheets()]);
    await _saveDiscoveryCache();
  }

  Future<void> _loadToplists() async {
    if (_currentPlatform.isEmpty) return;
    setState(() {
      _loadingToplists = true;
      // Keep whatever is on screen (cached data) until the refresh lands.
      if (_toplistGroups.isEmpty) _toplistGroups = [];
    });
    try {
      final titles = await _api.fetchToplistGroups(_currentPlatform);
      final groups = await Future.wait(titles.map((title) async {
        try {
          final items = await _api.fetchToplistGroup(_currentPlatform, title);
          return ToplistGroup(title: title, items: items);
        } catch (_) {
          return ToplistGroup(title: title);
        }
      }));
      if (!mounted) return;
      setState(() {
        _toplistGroups = groups;
      });
    } catch (_) {
      if (mounted) setState(() => _toplistGroups = []);
    } finally {
      if (mounted) setState(() => _loadingToplists = false);
    }
  }

  /// The feed previews the first few playlists only — the rest live on the
  /// dedicated 歌单广场 page — so one page is all that is ever requested here.
  Future<void> _loadSheets() async {
    if (_currentPlatform.isEmpty) return;
    setState(() => _loadingSheets = true);
    try {
      final result = await _api.fetchSheets(_currentPlatform, 1);
      if (!mounted) return;
      setState(() {
        _sheets = result.items.take(DiscoverStyle.sheetPreview).toList();
      });
    } catch (_) {
      // Keep whatever the cache restored; the section falls back to its empty
      // state only when there is genuinely nothing to show.
    } finally {
      if (mounted) setState(() => _loadingSheets = false);
    }
  }

  Future<void> _search({bool more = false}) async {
    final keyword = _searchController.text.trim();
    if (keyword.isEmpty) {
      _toast('请输入关键词');
      return;
    }
    if (_currentPlatform.isEmpty) return;
    final page = more ? _searchPage + 1 : 1;
    setState(() {
      _searching = true;
      if (!more) {
        _searchResults = [];
        _searchEnd = false;
      }
    });
    try {
      final result = await _api.search(_currentPlatform, keyword, page);
      if (!mounted) return;
      final known = _searchResults.map((s) => s.uniqueKey).toSet();
      final fresh = result.items.where((s) => known.add(s.uniqueKey)).toList();
      setState(() {
        _searchPage = page;
        _searchEnd = result.isEnd || (more && fresh.isEmpty);
        _searchResults = more ? [..._searchResults, ...fresh] : result.items;
      });
      _ensureSearchScrollable();
    } catch (e) {
      _toast('搜索失败: $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _onKeywordChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 600), () {
      if (_searchController.text.trim().isNotEmpty) _search();
    });
  }

  /// Opens the full toplist browser. The groups already fetched for the
  /// discover feed are handed over so the page paints immediately instead of
  /// showing a spinner for data we are looking at right now.
  void _openToplists() {
    if (_currentPlatform.isEmpty) {
      _toast('请先选择音乐源');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ToplistsScreen(
          api: _api,
          platform: _currentPlatform,
          initialGroups: _toplistGroups,
        ),
      ),
    );
  }

  /// Opens the full playlist browser, seeded with the preview already on the
  /// feed so the grid is populated on the first frame.
  void _openSheets() {
    if (_currentPlatform.isEmpty) {
      _toast('请先选择音乐源');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SheetsScreen(
          api: _api,
          platform: _currentPlatform,
          initialItems: _sheets,
        ),
      ),
    );
  }

  Future<void> _openCollection(
      MusicCollection item, String endpoint, String label) async {
    _toast('加载$label...');
    try {
      final platform = item.platform.isEmpty ? _currentPlatform : item.platform;
      final songs = await _api.fetchCollectionDetail(
        endpoint,
        platform,
        item.id,
        src: item.src,
      );
      if (!mounted) return;
      if (songs.isEmpty) {
        _toast('$label暂无歌曲');
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CollectionScreen(
            title: item.title.isEmpty ? label : item.title,
            artwork: item.artwork,
            platform: platform,
            label: label,
            songs: songs,
          ),
        ),
      );
    } catch (e) {
      _toast('$label加载失败');
    }
  }

  /// Fetches a collection and starts playing it without leaving the feed.
  /// Used by the hero card's inline play button.
  Future<void> _playCollection(
      MusicCollection item, String endpoint, String label) async {
    if (_heroLoading) return;
    setState(() => _heroLoading = true);
    try {
      final platform = item.platform.isEmpty ? _currentPlatform : item.platform;
      final songs = await _api.fetchCollectionDetail(
        endpoint,
        platform,
        item.id,
        src: item.src,
      );
      if (!mounted) return;
      if (songs.isEmpty) {
        _toast('$label暂无歌曲');
        return;
      }
      _player.appendAllAndPlay(songs);
      _toast('正在播放「${item.title}」');
    } catch (_) {
      _toast('$label播放失败');
    } finally {
      if (mounted) setState(() => _heroLoading = false);
    }
  }

  Future<void> _openDailyRecommend() async {
    if (_currentPlatform.isEmpty) {
      _toast('请先选择音乐源');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DailyRecommendScreen(
          api: _api,
          platform: _currentPlatform,
          recentPlays: context.read<PlayerState>().recentPlays,
          initialLimit: _recommendLimit,
        ),
      ),
    );
    _refreshRecommendLimit();
  }

  /// Plays a single track right after the current one, keeping the queue.
  void _playFromSearch(Song song) {
    context.read<PlayerState>().playNextAndPlay(song);
  }

  void _playAllSearch() {
    if (_searchResults.isEmpty) return;
    context.read<PlayerState>().appendAllAndPlay(_searchResults);
    _toast('已加入队列并开始播放（${_searchResults.length} 首）');
  }

  void _toast(String message) {
    if (!mounted) return;
    AppToast.show(context, message);
  }

  void _selectPlatform(MusicPlatform platform) {
    if (platform.platform == _currentPlatform) return;
    setState(() {
      _currentPlatform = platform.platform;
      _searchResults = [];
      _searchEnd = false;
      // Switching source must not show the previous platform's content.
      _toplistGroups = [];
      _sheets = [];
    });
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(_platformKey, platform.platform));
    // Show this platform's cached feed immediately, then refresh.
    _restoreCachedState();
    _loadDiscovery();
  }

  void _openSearch() {
    // Keep the current tab: closing search must return to where the user was
    // (opening it from 我的 used to jump back to 发现).
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocus.unfocus();
    setState(() => _searchOpen = false);
  }

  void _openPlayer() {
    final player = context.read<PlayerState>();
    if (player.currentSong == null) {
      _toast('还没有播放中的歌曲');
      return;
    }
    Navigator.of(context).push(fullPlayerRoute());
  }

  // ---- Derived data --------------------------------------------------------

  /// Single card at the top of the feed: the headline toplist plus its group
  /// name, which the hero shows as a corner pill. The old carousel rotated five
  /// covers and then repeated the same five lists immediately below it.
  (MusicCollection, String)? get _heroItem {
    for (final group in _toplistGroups) {
      if (group.items.isNotEmpty) return (group.items.first, group.title);
    }
    return null;
  }

  // ---- Shell ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Rebuild when the palette (light/dark) changes.
    context.watch<AppSettings>();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: _body(),
      ),
      bottomNavigationBar: _bottomNav(),
    );
  }

  Widget _body() {
    if (_searchOpen) return _searchTab();
    return _tab == 2 ? _mineTab() : _discoverTab();
  }

  Widget _bottomNav() {
    const barHeight = 56.0;
    const buttonSize = 64.0;
    const bottomMargin = 8.0;
    // Keeps the button's bottom on the same baseline as the tab labels, so the
    // disc rises 16px above the pill instead of floating in its centre.
    const bottomGap = 8.0;
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    // Only the centre entry needs playback state; watching it here rebuilt the
    // entire home page on every position tick (~5 times per second).
    final stackHeight = buttonSize + bottomGap + bottomMargin + bottomInset;
    final pillBottom = bottomMargin + bottomInset;
    final pillTop = stackHeight - pillBottom - barHeight;
    // Centre of the disc, expressed inside the pill's own coordinates.
    final notchCenterY = (buttonSize / 2) - pillTop;

    return SizedBox(
      height: stackHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 14,
            right: 14,
            bottom: pillBottom,
            height: barHeight,
            child: CustomPaint(
              painter: _PillPainter(
                color: AppColors.isDark
                    ? const Color(0xFF10131A)
                    : AppColors.bgCard,
                borderColor: AppColors.border,
                dropShadowColor: AppColors.isDark
                    ? const Color(0xCC000000)
                    : const Color(0x1A000000),
                notchShadowColor: AppColors.isDark
                    ? const Color(0x99000000)
                    : const Color(0x14000000),
                notchCenterY: notchCenterY,
                notchRadius: buttonSize / 2 + 3,
              ),
              child: Row(
                children: [
                  _navItem(0, Icons.explore_outlined, Icons.explore, '发现'),
                  const SizedBox(width: 76),
                  _navItem(2, Icons.person_outline, Icons.person, '我的'),
                ],
              ),
            ),
          ),
          // The disc sits in the hole cut out of the pill.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: Consumer<PlayerState>(
                builder: (context, player, _) => _playerEntry(player),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(int index, IconData icon, IconData activeIcon, String label) {
    // The search page is reachable from 发现, so keep that tab highlighted.
    final selected = _tab == index;
    return Expanded(
      // No InkWell: desktop hover/highlight rectangles look out of place here.
      // Selection is conveyed purely by icon + label colour.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _tab = index;
          _searchOpen = false;
        }),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? activeIcon : icon,
              size: 23,
              color: selected ? AppColors.accent : AppColors.text3,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? AppColors.accent : AppColors.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Centre entry that opens the full player; shows the current artwork.
  Widget _playerEntry(PlayerState player) {
    final song = player.currentSong;
    final playing = song != null;
    final hasArt = song != null && song.artwork.isNotEmpty;

    Widget inner;
    if (hasArt) {
      inner = CoverImage(url: song.artwork, width: 58, height: 58);
    } else if (playing) {
      inner = Container(
        decoration: BoxDecoration(gradient: kAccentGradient),
        alignment: Alignment.center,
        child: const Icon(Icons.graphic_eq, size: 22, color: Colors.white),
      );
    } else {
      inner = Container(
        color: AppColors.bgCard2,
        alignment: Alignment.center,
        child: Icon(Icons.play_arrow_rounded, size: 24, color: AppColors.text2),
      );
    }

    return GestureDetector(
      onTap: _openPlayer,
      child: Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.isDark
                ? const Color(0x26FFFFFF)
                : const Color(0x14000000),
          ),
          boxShadow: [
            BoxShadow(
              // A heavy black halo looks wrong on the light palette.
              color: AppColors.isDark
                  ? const Color(0x99000000)
                  : const Color(0x1A000000),
              blurRadius: AppColors.isDark ? 10 : 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipOval(child: inner),
      ),
    );
  }

  // ---- Discover ------------------------------------------------------------

  Widget _discoverTab() {
    final hero = _heroItem;
    // Flattened to the three headline lists, as the redesign shows: the group
    // name rides along as the third caption line instead of a section header.
    final entries = <ToplistEntry>[
      for (final group in _toplistGroups)
        for (final item in group.items) ToplistEntry(item, group.title),
    ].take(3).toList(growable: false);
    final featured = _sheets.isEmpty ? null : _sheets.first;
    final rest = _sheets.length > 1
        ? _sheets.sublist(1)
        : const <MusicCollection>[];
    // 标题与搜索框固定在顶部；搜索框以下的内容在剩余高度里滚动。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _discoverHeader(),
        _searchEntry(),
        Expanded(child: _discoverFeed(hero, entries, featured, rest)),
      ],
    );
  }

  /// Everything below the search box: quick entries, hero, toplists and the
  /// playlist preview.
  Widget _discoverFeed(
    (MusicCollection, String)? hero,
    List<ToplistEntry> entries,
    MusicCollection? featured,
    List<MusicCollection> rest,
  ) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _quickEntries()),
        if (hero != null)
          SliverToBoxAdapter(
            child: HeroCard(
              item: hero.$1,
              badge: hero.$2,
              loading: _heroLoading,
              onTap: () => _openCollection(
                  hero.$1, 'api/external/toplist-detail', '排行榜'),
              onPlay: () => _playCollection(
                  hero.$1, 'api/external/toplist-detail', '排行榜'),
            ),
          ),
        SliverToBoxAdapter(
          child: _sectionHeader(
            '排行榜',
            trailing: '全部榜单',
            onTap: _openToplists,
            dense: true,
          ),
        ),
        if (_loadingToplists && _toplistGroups.isEmpty)
          const SliverToBoxAdapter(child: ToplistSkeleton())
        else if (entries.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: const _Tip('当前平台暂无排行榜'),
            ),
          )
        else
          SliverToBoxAdapter(
            child: ToplistList(entries: entries, onTap: _openToplists),
          ),
        SliverToBoxAdapter(
          child: _sectionHeader(
            '推荐歌单',
            trailing: '全部歌单',
            onTap: _openSheets,
            dense: true,
          ),
        ),
        if (_loadingSheets && _sheets.isEmpty)
          const SliverToBoxAdapter(child: SheetSkeleton())
        else if (featured == null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: const _Tip('当前平台暂无推荐歌单'),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: FeaturedSheetCard(
              sheet: featured,
              onTap: () =>
                  _openCollection(featured, 'api/external/sheet-detail', '歌单'),
            ),
          ),
          if (rest.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              sliver: SheetGridSliver(
                items: rest,
                onTap: (sheet) => _openCollection(
                    sheet, 'api/external/sheet-detail', '歌单'),
              ),
            ),
        ],
        // Extra room so content does not crowd the floating player button.
        const SliverToBoxAdapter(child: SizedBox(height: 44)),
      ],
    );
  }

  /// Four personalised entries directly under the search field, exactly as the
  /// redesign lays them out: 40px circles on a 4-way split row.
  Widget _quickEntries() {
    final entries = <(IconData, String, VoidCallback)>[
      (Icons.card_giftcard, '每日推荐', _openDailyRecommend),
      (Icons.graphic_eq, '私人电台', _startRadio),
      (Icons.favorite_rounded, '猜你喜欢', _openGuessYouLike),
      (Icons.queue_music_rounded, '歌单广场', _openSheets),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
      child: Row(
        children: [
          for (final (icon, label, onTap) in entries)
            Expanded(
              child: Pressable(
                onTap: onTap,
                scale: 0.94,
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.bgCard2,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 15, color: AppColors.accent),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.text2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Songs the app already knows this listener likes: favourites first, then
  /// recent plays, de-duplicated and shuffled.
  List<Song> _tastePool() {
    final seen = <String>{};
    final pool = <Song>[];
    for (final song in [
      ...context.read<LibraryState>().favorites,
      ..._player.recentPlays,
    ]) {
      if (seen.add(song.uniqueKey)) pool.add(song);
    }
    pool.shuffle();
    return pool;
  }

  void _startRadio() {
    final pool = _tastePool();
    if (pool.length < 3) {
      _toast('多听几首、多点收藏，电台才会懂你');
      return;
    }
    final queue = pool.take(40).toList();
    _player.appendAllAndPlay(queue);
    _toast('私人电台已开启 · ${queue.length} 首');
  }

  void _openGuessYouLike() {
    final pool = _tastePool();
    if (pool.isEmpty) {
      _toast('先收藏几首歌，再来看猜你喜欢');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectionScreen(
          title: '猜你喜欢',
          label: '猜你喜欢',
          platform: _currentPlatform,
          songs: pool.take(30).toList(),
        ),
      ),
    );
  }

  /// "周三 · 晚上好" — the greeting the redesign specified in place of the
  /// fixed tagline, so the header carries a little live context.
  String _greeting() {
    final now = DateTime.now();
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final hour = now.hour;
    final String part;
    if (hour < 6) {
      part = '凌晨好';
    } else if (hour < 12) {
      part = '早上好';
    } else if (hour < 14) {
      part = '中午好';
    } else if (hour < 18) {
      part = '下午好';
    } else {
      part = '晚上好';
    }
    return '${weekdays[now.weekday - 1]} · $part';
  }

  Widget _discoverHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '发现',
                  style: TextStyle(
                    fontSize: 19,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.4,
                    color: AppColors.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _greeting(),
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.text2,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _platformChip(),
          ),
        ],
      ),
    );
  }

  Widget _platformChip() {
    return Pressable(
      onTap: _platforms.isEmpty
          ? null
          : () => showPlatformPicker(
                context,
                platforms: _platforms,
                current: _currentPlatform,
                onSelect: _selectPlatform,
              ),
      scale: 0.96,
      child: Container(
        constraints: const BoxConstraints(minHeight: 26),
        padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
        decoration: BoxDecoration(
          color: AppColors.bgCard,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 88),
              child: Text(
                _currentPlatform.isEmpty ? '音乐源' : _currentPlatform,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.text,
                ),
              ),
            ),
            Icon(Icons.keyboard_arrow_down,
                size: 13, color: AppColors.text2),
          ],
        ),
      ),
    );
  }

  Widget _searchEntry() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Pressable(
        onTap: _openSearch,
        scale: 0.985,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(Icons.search, size: 17, color: AppColors.text3),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '搜索歌曲、歌手、专辑',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: DiscoverStyle.fontBody,
                    color: AppColors.text3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [dense] is the discover-feed flavour from the redesign: a 13px caption
  /// row with the link flush to the 16px page margin. The "我的" page keeps the
  /// taller default.
  Widget _sectionHeader(String title,
      {String? trailing,
      VoidCallback? onTap,
      Widget? action,
      bool dense = false}) {
    final height = dense ? 24.0 : 32.0;
    return Padding(
      padding: dense
          ? const EdgeInsets.fromLTRB(16, 14, 16, 0)
          : const EdgeInsets.fromLTRB(20, 18, 16, 10),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            Container(
              width: 2,
              height: dense ? 12 : 13,
              decoration: BoxDecoration(
                gradient: kAccentGradient,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
            SizedBox(width: dense ? 6 : 8),
            Text(
              title,
              style: TextStyle(
                fontSize: dense ? 13 : DiscoverStyle.fontSection,
                fontWeight: dense ? FontWeight.w500 : FontWeight.w600,
                color: AppColors.text,
              ),
            ),
            const Spacer(),
            if (trailing != null)
              Pressable(
                onTap: onTap,
                scale: 0.94,
                child: Container(
                  height: height,
                  padding: EdgeInsets.symmetric(horizontal: dense ? 0 : 4),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        trailing,
                        style: TextStyle(
                          fontSize: DiscoverStyle.fontCaption,
                          color: AppColors.text3,
                        ),
                      ),
                      if (onTap != null)
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 15,
                          color: AppColors.text3,
                        ),
                    ],
                  ),
                ),
              ),
            if (action != null) ...[
              const SizedBox(width: 2),
              action,
            ],
          ],
        ),
      ),
    );
  }

  // ---- Search --------------------------------------------------------------

  Widget _searchTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 14, 16, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回发现',
                icon: Icon(Icons.arrow_back_ios_new_rounded,
                    size: 18, color: AppColors.text),
                onPressed: _closeSearch,
              ),
              Expanded(
                child: Container(
                  height: 42,
                  padding: const EdgeInsets.only(left: 12, right: 4),
                  decoration: BoxDecoration(
                    color: AppColors.bgCard,
                    borderRadius: BorderRadius.circular(21),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.search, size: 18, color: AppColors.text3),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          focusNode: _searchFocus,
                          textInputAction: TextInputAction.search,
                          onChanged: (value) {
                            setState(() {});
                            _onKeywordChanged(value);
                          },
                          onSubmitted: (_) => _search(),
                          style: TextStyle(fontSize: 14, color: AppColors.text),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: '搜索歌曲、歌手、专辑',
                            hintStyle:
                                TextStyle(color: AppColors.text3, fontSize: 13),
                          ),
                        ),
                      ),
                      if (_searchController.text.isNotEmpty)
                        IconButton(
                          icon: Icon(Icons.close,
                              size: 17, color: AppColors.text3),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {
                              _searchResults = [];
                              _searchEnd = false;
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _search(),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: Text(
                    '搜索',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _searchBody()),
      ],
    );
  }

  Widget _searchBody() {
    if (_searchResults.isEmpty && !_searching) {
      return const _EmptyState(icon: '♪', text: '输入关键词，发现喜欢的声音');
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
          child: Row(
            children: [
              Text(
                _searching ? '搜索中...' : '共 ${_searchResults.length} 首',
                style: TextStyle(fontSize: 12, color: AppColors.text2),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _searchResults.isEmpty ? null : _playAllSearch,
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('播放全部', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _searchListController,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
            itemCount: _searchResults.length + (_searchEnd ? 0 : 1),
            itemBuilder: (context, index) {
              if (index >= _searchResults.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: _searching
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
                              SizedBox(width: 8),
                              Text('正在加载更多',
                                  style: TextStyle(
                                      fontSize: 11, color: AppColors.text2)),
                            ],
                          )
                        : Text(
                            '上滑加载更多',
                            style:
                                TextStyle(fontSize: 11, color: AppColors.text3),
                          ),
                  ),
                );
              }
              final song = _searchResults[index];
              return SongTile(
                song: song,
                onTap: () => _playFromSearch(song),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---- Mine ----------------------------------------------------------------

  Widget _mineTab() {
    final player = context.watch<PlayerState>();
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _mineHeader()),
        SliverToBoxAdapter(child: _profileCard(player)),
        SliverToBoxAdapter(child: _promoBanner()),
        SliverToBoxAdapter(child: _mineTabs()),
        ..._mineSectionSlivers(player),
        const SliverToBoxAdapter(child: SizedBox(height: 44)),
      ],
    );
  }

  Widget _mineHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 6, 4),
      child: Row(
        children: [
          Text(
            '我的',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: AppColors.text,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: '同步音源',
            icon: Icon(Icons.sync_rounded, size: 20, color: AppColors.text2),
            onPressed: _importSources,
          ),
          IconButton(
            tooltip: '搜索',
            icon: Icon(Icons.search, size: 21, color: AppColors.text2),
            onPressed: _openSearch,
          ),
          IconButton(
            tooltip: '设置',
            icon:
                Icon(Icons.settings_outlined, size: 21, color: AppColors.text2),
            onPressed: _openSettings,
          ),
        ],
      ),
    );
  }

  Widget _profileCard(PlayerState player) {
    final song = player.currentSong;
    final hasArt = song != null && song.artwork.isNotEmpty;
    final dark = AppColors.isDark;
    final titleColor = dark ? Colors.white : AppColors.text;
    final subColor = dark ? const Color(0xCCFFFFFF) : AppColors.text2;
    final queueIconColor = dark ? Colors.white : AppColors.text;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Container(
        height: 128,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: dark
              ? const [
                  BoxShadow(
                    color: Color(0x59000000),
                    blurRadius: 26,
                    offset: Offset(0, 12),
                  ),
                ]
              : null,
        ),
        // Painted above every child: covers the anti-aliased rim left by the
        // rounded clip, which otherwise shows up as a thin grey outline.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: dark ? const Color(0x1FFFFFFF) : Colors.white,
            width: 1.2,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 0. Opaque base: nothing bleeds through the rounded clip.
              DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF0B0C12) : Colors.white,
                ),
              ),
              // 1. Blurred artwork. It must be scaled far beyond the blur
              //    radius, otherwise the faded image edge is what gets clipped
              //    and shows up as a thin grey ring around the card.
              if (hasArt)
                RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Transform.scale(
                      scale: 2.6,
                      child: CoverImage(url: song.artwork),
                    ),
                  ),
                )
              else
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF3A2440), Color(0xFF1A2433)],
                    ),
                  ),
                ),
              // 2. Milky tint on top of the blurred artwork. Light mode uses a
              //    flat tint: a directional gradient made the left edge more
              //    transparent than the centre, so the anti-aliased clip drew
              //    a visible darker line along the border.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: dark
                      ? const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0x990A0B10), Color(0xB30A0B10)],
                        )
                      : null,
                  color: dark ? null : const Color(0xC7FFFFFF),
                ),
              ),
              // 3. Diagonal sheen so the surface reads as glass.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [Color(0x14FFFFFF), Color(0x00FFFFFF)]
                        : const [Color(0x59FFFFFF), Color(0x00FFFFFF)],
                    stops: const [0.0, 0.6],
                  ),
                ),
              ),
              // Thin accent line along the bottom edge (dark mode only — on the
              // light palette it reads as a bright red underline).
              if (dark)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    height: 2,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0x00FF4D6D),
                          AppColors.accent,
                          AppColors.accent2,
                          const Color(0x009B51E0),
                        ],
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    // Avatar: live artwork while playing, gradient note otherwise.
                    Container(
                      width: 56,
                      height: 56,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: kAccentGradient,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x4DFF4D6D),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: hasArt
                            ? CoverImage(
                                url: song.artwork, width: 52, height: 52)
                            : Container(
                                color: dark
                                    ? const Color(0xFF15161C)
                                    : const Color(0xFFF2F3F7),
                                alignment: Alignment.center,
                                child: Icon(Icons.music_note,
                                    size: 26, color: titleColor),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '音乐爱好者',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: titleColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              // VIP badge with a soft glow.
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xFFFFD37A),
                                      Color(0xFFE8A33D)
                                    ],
                                  ),
                                  borderRadius:
                                      BorderRadius.all(Radius.circular(7)),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Color(0x59E8A33D),
                                      blurRadius: 8,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1),
                                  child: Text(
                                    'VIP',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF3A2400),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          GestureDetector(
                            onTap: () => setState(() => _tab = 0),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    _currentPlatform.isEmpty
                                        ? '去发现今日推荐'
                                        : '$_currentPlatform · 去发现今日推荐',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: subColor,
                                    ),
                                  ),
                                ),
                                Icon(Icons.chevron_right,
                                    size: 14, color: subColor),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Queue shortcut with a frosted round backdrop.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => showQueueSheet(context),
                      child: Tooltip(
                        message: '播放队列',
                        child: Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dark
                                ? const Color(0x26FFFFFF)
                                : const Color(0x0F000000),
                            border: Border.all(
                              color: dark
                                  ? const Color(0x33FFFFFF)
                                  : const Color(0x1A000000),
                            ),
                          ),
                          child: Icon(Icons.queue_music_rounded,
                              size: 20, color: queueIconColor),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _promoBanner() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: GestureDetector(
        onTap: _openDailyRecommend,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.card_giftcard,
                    size: 15, color: AppColors.accent),
              ),
              const SizedBox(width: 8),
              Text(
                '每日推荐',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFF3D2A00),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF8A6B1F)),
                ),
                child: const Text(
                  'NEW',
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFFFD37A),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '每天 $_recommendLimit 首 · 按口味生成',
                style: TextStyle(fontSize: 11, color: AppColors.text2),
              ),
              Icon(Icons.chevron_right, size: 16, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mineTabs() {
    const tabs = ['音乐', '队列', '音乐源'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _mineSection = i),
              child: Padding(
                padding: const EdgeInsets.only(right: 26),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          tabs[i],
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: _mineSection == i
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: _mineSection == i
                                ? AppColors.text
                                : AppColors.text2,
                          ),
                        ),
                        if (i == 2 && _platforms.isNotEmpty) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.accent2.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${_platforms.length}',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFC9A2FF),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: 18,
                      height: 3,
                      decoration: BoxDecoration(
                        color: _mineSection == i
                            ? AppColors.accent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _mineSectionSlivers(PlayerState player) {
    switch (_mineSection) {
      case 1:
        return _queueSection(player);
      case 2:
        return _sourceSection();
      default:
        return _musicSection(player);
    }
  }

  List<Widget> _musicSection(PlayerState player) {
    final toplistCount =
        _toplistGroups.fold<int>(0, (sum, group) => sum + group.items.length);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _StatCard(
                      icon: Icons.favorite_rounded,
                      color: const Color(0xFFFF7A93),
                      label: '收藏',
                      count: context.watch<LibraryState>().favorites.length,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const FavoritesScreen()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _StatCard(
                      icon: Icons.phone_iphone_rounded,
                      color: const Color(0xFF7A8CFF),
                      label: '音乐源',
                      count: _platforms.length,
                      onTap: () => setState(() => _mineSection = 2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  children: [
                    _StatCard(
                      icon: Icons.history_rounded,
                      color: const Color(0xFF7BD8C0),
                      label: '最近',
                      count: player.recentPlays.length,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const RecentPlaysScreen()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _StatCard(
                      icon: Icons.bar_chart_rounded,
                      color: const Color(0xFFC8A2FF),
                      label: '榜单',
                      count: toplistCount,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ToplistsScreen(
                            api: _api,
                            platform: _currentPlatform,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: _sectionHeader(
          '我的歌单',
          trailing: '${context.watch<LibraryState>().playlists.length} 个',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _createPlaylist,
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(Icons.add, size: 16, color: AppColors.accent),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const ManagePlaylistsScreen()),
                ),
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.bgCard2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Icon(Icons.tune_rounded,
                      size: 15, color: AppColors.text2),
                ),
              ),
            ],
          ),
        ),
      ),
      if (context.watch<LibraryState>().playlists.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
            child: Text(
              '还没有歌单，点击右上角「+」创建',
              style: TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          ),
        )
      else
        SliverToBoxAdapter(child: _playlistList()),
      SliverToBoxAdapter(
        child: _MineRow(
          icon: Icons.sync_alt_rounded,
          iconColor: const Color(0xFF7BD8C0),
          title: '导入其他 APP 的歌单',
          subtitle: '从音乐源同步',
          onTap: _importSources,
        ),
      ),
      if (player.currentSong != null)
        SliverToBoxAdapter(child: _nowPlayingCard(player)),
    ];
  }

  List<Widget> _queueSection(PlayerState player) {
    return [
      SliverToBoxAdapter(
        child: _sectionHeader(
          '播放队列',
          trailing:
              player.playlist.isEmpty ? null : '${player.playlist.length} 首',
          onTap: player.playlist.isEmpty ? null : () => showQueueSheet(context),
        ),
      ),
      if (player.playlist.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: _EmptyState(icon: '♫', text: '队列还是空的，去发现页挑一首吧'),
          ),
        )
      else
        SliverList.builder(
          itemCount: player.playlist.length,
          itemBuilder: (context, index) {
            final song = player.playlist[index];
            final active = index == player.currentIndex;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: SongTile(
                song: song,
                playing: active,
                onTap: () => player.playAt(index),
                removeLabel: '从播放队列移除',
                onRemove: () => player.removeFromPlaylist(index),
              ),
            );
          },
        ),
    ];
  }

  List<Widget> _sourceSection() {
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 10),
          child: Row(
            children: [
              Text(
                '音乐源',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_platforms.length} 个已启用',
                style: TextStyle(fontSize: 11, color: AppColors.text2),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _importSources,
                icon: const Icon(Icons.sync_rounded, size: 17),
                label: const Text('同步音源', style: TextStyle(fontSize: 13)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 34),
                ),
              ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(child: _platformList()),
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            '点击「同步音源」从服务端获取最新的音源列表',
            style: TextStyle(fontSize: 11, color: AppColors.text3),
          ),
        ),
      ),
    ];
  }

  Future<void> _importSources() async {
    try {
      final platforms = await _api.fetchPlatforms();
      if (!mounted) return;
      setState(() {
        _platforms = platforms;
        if ((_currentPlatform.isEmpty ||
                platforms.every((p) => p.platform != _currentPlatform)) &&
            platforms.isNotEmpty) {
          _currentPlatform = platforms.first.platform;
        }
      });
      _toast('已同步 ${platforms.length} 个音源');
      if (_toplistGroups.isEmpty && _currentPlatform.isNotEmpty) {
        _loadDiscovery();
      }
    } catch (e) {
      _toast('同步失败: $e');
    }
  }

  /// Read-only playlist list; ordering is handled in the manage screen.
  Widget _playlistList() {
    final playlists = context.watch<LibraryState>().playlists;
    return Column(
      children: [
        for (final playlist in playlists)
          _MineRow(
            key: ValueKey(playlist.id),
            icon: Icons.queue_music_rounded,
            iconColor: const Color(0xFFC8A2FF),
            title: playlist.name,
            subtitle: '${playlist.songs.length} 首',
            leading:
                playlist.songs.isEmpty || playlist.songs.first.artwork.isEmpty
                    ? null
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CoverImage(
                            url: playlist.songs.first.artwork,
                            width: 40,
                            height: 40),
                      ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PlaylistDetailScreen(playlistId: playlist.id),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _createPlaylist() async {
    final name = await promptPlaylistName(context);
    if (name == null || name.trim().isEmpty || !mounted) return;
    final playlist = await context.read<LibraryState>().createPlaylist(name);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaylistDetailScreen(playlistId: playlist.id),
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          api: _api,
          platforms: _platforms,
          currentPlatform: _currentPlatform,
          onPlatformChanged: _selectPlatform,
        ),
      ),
    );
    _refreshRecommendLimit();
  }

  Widget _nowPlayingCard(PlayerState player) {
    final song = player.currentSong!;
    final dark = AppColors.isDark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xFF221726), Color(0xFF161822)]
                : const [Color(0xFFFFFFFF), Color(0xFFFDF3F6)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: dark ? AppColors.border : const Color(0x0F000000),
          ),
          boxShadow: dark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x0F000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ],
        ),
        child: Row(
          children: [
            CoverImage(url: song.artwork, width: 52, height: 52, radius: 14),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '正在播放',
                    style: TextStyle(fontSize: 10, color: AppColors.text2),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    song.title.isEmpty ? '未知歌曲' : song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    song.artist.isEmpty ? '未知歌手' : song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: AppColors.text2),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: player.togglePlay,
              icon: Icon(
                player.isPlaying ? Icons.pause_circle : Icons.play_circle,
                size: 38,
                color: AppColors.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _platformList() {
    if (_platforms.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 20),
        child: _Tip('未获取到音乐源'),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            for (var i = 0; i < _platforms.length; i++)
              InkWell(
                onTap: () => _selectPlatform(_platforms[i]),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Row(
                    children: [
                      Icon(
                        _platforms[i].platform == _currentPlatform
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 18,
                        color: _platforms[i].platform == _currentPlatform
                            ? AppColors.accent
                            : AppColors.text3,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _platforms[i].platform,
                          style: TextStyle(
                            fontSize: 13,
                            color: _platforms[i].platform == _currentPlatform
                                ? AppColors.text
                                : AppColors.text2,
                          ),
                        ),
                      ),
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

// ---- Cards -----------------------------------------------------------------

/// Statistic tile used on the "我的" page, styled after mainstream players:
/// a pastel icon block with stacked plates plus label and count.
class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final int count;
  final VoidCallback? onTap;

  const _StatCard({
    required this.icon,
    required this.color,
    required this.label,
    required this.count,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bgCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 62,
              height: 62,
              child: Stack(
                children: [
                  Positioned(
                    right: 0,
                    top: 12,
                    child: _plate(color.withValues(alpha: 0.18), 44),
                  ),
                  Positioned(
                    right: 7,
                    top: 6,
                    child: _plate(color.withValues(alpha: 0.3), 46),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            color.withValues(alpha: 0.85),
                            color.withValues(alpha: 0.55),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(icon, size: 24, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$count',
                    style: TextStyle(fontSize: 11, color: AppColors.text2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _plate(Color color, double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
      ),
    );
  }
}

class _MineRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  /// Overrides the default icon tile (e.g. a playlist cover).
  final Widget? leading;

  const _MineRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              leading ??
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: iconColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, size: 20, color: iconColor),
                  ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: AppColors.text2),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded pill with a circular hole cut out for the player disc, plus an
/// inner shadow around the hole so the disc looks recessed.
class _PillPainter extends CustomPainter {
  final Color color;
  final Color borderColor;
  final Color dropShadowColor;
  final Color notchShadowColor;
  final double notchCenterY;
  final double notchRadius;

  const _PillPainter({
    required this.color,
    required this.borderColor,
    required this.notchCenterY,
    required this.notchRadius,
    this.dropShadowColor = const Color(0xCC000000),
    this.notchShadowColor = const Color(0x99000000),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bar = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.height / 2),
      ));
    final hole = Path()
      ..addOval(Rect.fromCircle(
        center: Offset(size.width / 2, notchCenterY),
        radius: notchRadius,
      ));
    final pill = Path.combine(PathOperation.difference, bar, hole);

    // Drop shadow of the whole pill.
    canvas.drawShadow(pill, dropShadowColor, AppColors.isDark ? 12 : 8, false);

    canvas.drawPath(pill, Paint()..color = color);
    canvas.drawPath(
      pill,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    // Inner shadow hugging the hole => depth.
    canvas.drawCircle(
      Offset(size.width / 2, notchCenterY),
      notchRadius + 1,
      Paint()
        ..color = notchShadowColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = AppColors.isDark ? 7 : 4
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
  }

  @override
  bool shouldRepaint(covariant _PillPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.dropShadowColor != dropShadowColor ||
      oldDelegate.notchShadowColor != notchShadowColor ||
      oldDelegate.notchCenterY != notchCenterY ||
      oldDelegate.notchRadius != notchRadius;
}

class _Tip extends StatelessWidget {
  final String text;
  const _Tip(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, color: AppColors.text2)),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String icon;
  final String text;
  const _EmptyState({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(icon,
              style:
                  TextStyle(fontSize: 42, color: AppColors.text3, height: 1.2)),
          const SizedBox(height: 12),
          Text(text, style: TextStyle(fontSize: 13, color: AppColors.text2)),
        ],
      ),
    );
  }
}
