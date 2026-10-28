import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicplayer/models/music_collection.dart';
import 'package:musicplayer/theme.dart';
import 'package:musicplayer/widgets/discover_cards.dart';
import 'package:musicplayer/widgets/pressable.dart';

/// The tester has no system fonts, so every glyph would render as a box.
/// Loading a real CJK face keeps the captured PNG readable, and the app's own
/// tree-shaken icon font keeps the icons from rendering as tofu.
Future<void> _loadFonts() async {
  const cjk = [
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\Deng.ttf',
  ];
  for (final path in cjk) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
    break;
  }
  final icons = File(
    'build/windows/x64/runner/Debug/data/flutter_assets/fonts/'
    'MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    final bytes = icons.readAsBytesSync();
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }
}

MusicCollection _item(String title,
    {int plays = 0, String platform = '酷我音乐网'}) {
  return MusicCollection(
    id: title,
    title: title,
    playCount: plays,
    platform: platform,
  );
}

/// Flattens the groups the way the feed does: three rows plus their category.
List<ToplistEntry> _entries() => [
      ToplistEntry(_item('酷我热歌榜', plays: 520000), '官方榜'),
      ToplistEntry(_item('酷我飙升榜', plays: 310000), '官方榜'),
      ToplistEntry(_item('酷我新歌榜', plays: 180000), '官方榜'),
    ];

/// Locks the surface to the phone size the layout was tuned for and applies the
/// palette. The palette has to be applied *before* the widget tree is built,
/// because Text captures its colour at construction time.
void _phoneSurface(WidgetTester tester,
    {Brightness brightness = Brightness.light}) {
  AppColors.apply(brightness);
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _host(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: buildTheme(brightness),
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: RepaintBoundary(
        key: const ValueKey('capture'),
        // The page colour must live inside the boundary, otherwise the capture
        // has a transparent background and both palettes look the same.
        child: Container(
          color: AppColors.bg,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [child],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(r'D:\tmp\discover_shots');
    dir.createSync(recursive: true);
    File('${dir.path}\\$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Static copy of the feed header/search/quick-entry row, used only to render
/// a full first screen in tests (the real ones live in HomeScreen and need
/// providers). Geometry mirrors the approved design frame exactly.
Widget _previewTop() {
  const quick = [
    (Icons.card_giftcard, '每日推荐'),
    (Icons.graphic_eq, '私人电台'),
    (Icons.favorite_rounded, '猜你喜欢'),
    (Icons.queue_music_rounded, '歌单广场'),
  ];
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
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
                  Text('周三 · 晚上好',
                      style: TextStyle(fontSize: 11, color: AppColors.text2)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Container(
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
                    Text('网易云',
                        style: TextStyle(fontSize: 11, color: AppColors.text)),
                    Icon(Icons.keyboard_arrow_down,
                        size: 13, color: AppColors.text2),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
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
              Icon(Icons.search, size: 12, color: AppColors.text3),
              const SizedBox(width: 7),
              Text('搜索歌曲、歌手、专辑',
                  style: TextStyle(fontSize: 12, color: AppColors.text3)),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
        child: Row(
          children: [
            for (final (icon, label) in quick)
              Expanded(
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
                    Text(label,
                        style:
                            TextStyle(fontSize: 11, color: AppColors.text2)),
                  ],
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

Widget _previewSectionHeader(String title, String trailing) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
    child: SizedBox(
      height: 24,
      child: Row(
        children: [
          Container(
            width: 2,
            height: 12,
            decoration: BoxDecoration(
              gradient: kAccentGradient,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
          const SizedBox(width: 6),
          Text(title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.text,
              )),
          const Spacer(),
          Text(trailing,
              style: TextStyle(fontSize: 11, color: AppColors.text3)),
          Icon(Icons.chevron_right_rounded, size: 14, color: AppColors.text3),
        ],
      ),
    ),
  );
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('first screen stacks like the design frame', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _previewTop(),
          HeroCard(
            item: _item('酷我飙升榜', plays: 120000000),
            badge: '飙升榜',
            onTap: () {},
            onPlay: () {},
          ),
          _previewSectionHeader('排行榜', '全部榜单'),
          ToplistList(entries: _entries(), onTap: () {}),
        ],
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // HeroCard starts at its own top margin, so the span to the list is:
    // margin 14 + card 158 + section gap 14 + section row 24.
    final heroTop = tester.getTopLeft(find.byType(HeroCard)).dy;
    final listTop = tester.getTopLeft(find.byType(ToplistList)).dy;
    expect(listTop - heroTop, closeTo(14 + 158 + 14 + 24, 2));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'first_screen_light');
  });

  testWidgets('first screen also holds up in dark mode', (tester) async {
    _phoneSurface(tester, brightness: Brightness.dark);
    await tester.pumpWidget(_host(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _previewTop(),
          HeroCard(
            item: _item('酷我飙升榜', plays: 120000000),
            badge: '飙升榜',
            onTap: () {},
            onPlay: () {},
          ),
          _previewSectionHeader('排行榜', '全部榜单'),
          ToplistList(entries: _entries(), onTap: () {}),
        ],
      ),
      brightness: Brightness.dark,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'first_screen_dark');
  });

  testWidgets('hero card is 14 + 158 tall and does not overflow',
      (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(HeroCard(
      item: _item('酷我热歌榜', plays: 520000),
      badge: '官方榜',
      onTap: () {},
      onPlay: () {},
    )));
    await tester.pump(const Duration(milliseconds: 300));

    final size = tester.getSize(find.byType(HeroCard));
    expect(size.width, 420);
    expect(size.height, 14 + DiscoverStyle.heroHeight);
    expect(find.text('官方榜'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'hero_light');
  });

  testWidgets('hero card survives a long title in dark mode', (tester) async {
    _phoneSurface(tester, brightness: Brightness.dark);
    await tester.pumpWidget(_host(
      HeroCard(
        item: _item('2026年最受欢迎的中文流行歌曲精选合集排行榜', plays: 98765432),
        badge: '特色榜',
        onTap: () {},
        onPlay: () {},
      ),
      brightness: Brightness.dark,
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'hero_dark_long');
  });

  testWidgets('toplist rows keep the 69px rhythm', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      ToplistList(entries: _entries(), onTap: () {}),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    // 8px top inset + three 69px rows + two 1px hairlines.
    expect(tester.getSize(find.byType(ToplistList)).height, 8 + 69 * 3 + 2);
    expect(find.text('酷我热歌榜'), findsOneWidget);
    expect(find.text('52.0万 次播放 · 酷我音乐网'), findsOneWidget);
    await _capture(tester, 'toplist_light');
  });

  testWidgets('featured sheet is 10 + 106 tall', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(FeaturedSheetCard(
      sheet: _item('【韩流来袭】韩国天团经典音乐', plays: 521000),
      onTap: () {},
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(find.byType(FeaturedSheetCard)).height, 116);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'sheet_featured_light');
  });

  testWidgets('sheet grid tile fits a 188px column', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: DiscoverStyle.page),
        // Align keeps the width loose: the host Column stretches its children,
        // which would otherwise override the 188px box.
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 188,
            height: 236,
            child: SheetTileCard(
              sheet: _item('华语流行经典老歌 500 首', plays: 1230000),
              onTap: () {},
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    // The cover is square; only the title block sits underneath it.
    expect(tester.getSize(find.byType(AspectRatio).first),
        const Size(188, 188));
    expect(tester.getSize(find.byType(SheetTileCard)), const Size(188, 236));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'sheet_tile_light');
  });

  testWidgets('playlist grid keeps two 188px columns', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      SizedBox(
        height: 240,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: DiscoverStyle.page),
              sliver: SheetGridSliver(
                items: [
                  _item('华语流行经典老歌 500 首'),
                  _item('深夜书房 · 不打扰的轻音乐'),
                ],
                onTap: (_) {},
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    // 420 - 2*16 padding - 12 gap => two 188px columns.
    expect(tester.getSize(find.byType(SheetTileCard).first).width,
        closeTo(188, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('discover previews 1 wide card plus a 2x2 grid', (tester) async {
    _phoneSurface(tester);
    final preview = [
      for (var i = 0; i < DiscoverStyle.sheetPreview; i++)
        _item('推荐歌单 $i', plays: 12000 * (i + 1)),
    ];
    await tester.pumpWidget(_host(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _previewSectionHeader('推荐歌单', '全部歌单'),
          FeaturedSheetCard(sheet: preview.first, onTap: () {}),
          SizedBox(
            // Two 227px rows plus the 16px gap.
            height: 470,
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                      DiscoverStyle.page, 14, DiscoverStyle.page, 0),
                  sliver: SheetGridSliver(
                    items: preview.sublist(1),
                    onTap: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    // Exactly four tiles follow the featured card: the feed is a preview, not
    // the whole library.
    expect(find.byType(SheetTileCard), findsNWidgets(4));
    // Covers stay square, matching what the playlist page renders.
    final cover = tester.getSize(find.byType(AspectRatio).first);
    expect(cover.height, closeTo(cover.width, 1.5));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'sheet_preview_light');
  });

  testWidgets('skeletons render while data loads', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToplistSkeleton(),
          SizedBox(height: 16),
          SheetSkeleton(),
        ],
      ),
    ));
    // Pulsing skeletons never settle; pump a fixed span instead.
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'skeleton_light');
  });

  testWidgets('pressable scales down while held', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(
      Center(
        child: Pressable(
          onTap: () {},
          child: Container(
            key: const ValueKey('target'),
            width: 120,
            height: 60,
            color: Colors.blue,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('target'))),
    );
    // TapGestureRecognizer fires onTapDown after its 100ms deadline.
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 160));
    // getRect goes through localToGlobal, so it reflects the scale transform.
    expect(tester.getRect(find.byKey(const ValueKey('target'))).width,
        closeTo(120 * 0.97, 1.0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('target'))).width,
        closeTo(120, 1.0));
  });
}
