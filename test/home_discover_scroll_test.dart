import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicplayer/models/music_collection.dart';
import 'package:musicplayer/models/music_platform.dart';
import 'package:musicplayer/screens/home_screen.dart';
import 'package:musicplayer/services/api_service.dart';
import 'package:musicplayer/state/app_settings.dart';
import 'package:musicplayer/state/library_state.dart';
import 'package:musicplayer/state/player_state.dart';
import 'package:musicplayer/theme.dart';
import 'package:musicplayer/widgets/discover_cards.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts() async {
  for (final path in const [
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\Deng.ttf',
  ]) {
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

const _captureKey = ValueKey('home-capture');

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(r'D:\tmp\discover_shots');
    dir.createSync(recursive: true);
    File('${dir.path}\\$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

MusicCollection _chart(String id, String title, int plays) => MusicCollection(
      id: id,
      title: title,
      playCount: plays,
      platform: '酷我音乐网',
    );

MusicCollection _sheet(String id) => MusicCollection(
      id: id,
      title: '歌单 $id 是一个足够长的标题会折成两行',
      playCount: 100000,
      platform: '酷我音乐网',
    );

class _FakeApi extends ApiService {
  _FakeApi();

  @override
  Future<List<MusicPlatform>> fetchPlatforms() async =>
      [MusicPlatform(platform: '酷我音乐网')];

  @override
  Future<List<String>> fetchToplistGroups(String platform) async => ['官方榜'];

  @override
  Future<List<MusicCollection>> fetchToplistGroup(
          String platform, String group) async =>
      [
        _chart('a', '酷我热歌榜', 521000),
        _chart('b', '酷我飙升榜', 310000),
        _chart('c', '酷我新歌榜', 180000),
      ];

  @override
  Future<Paged<MusicCollection>> fetchSheets(
      String platform, int page) async {
    return Paged(
      [for (var i = 0; i < 5; i++) _sheet('s$i')],
      true,
    );
  }
}

void _phoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpHome(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final api = _FakeApi();
  final player = PlayerState(api);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiService>.value(value: api),
        ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
        ChangeNotifierProvider<PlayerState>.value(value: player),
        ChangeNotifierProvider<LibraryState>(create: (_) => LibraryState()),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: RepaintBoundary(key: _captureKey, child: const HomeScreen()),
      ),
    ),
  );
  // Feed data resolves through a few async hops; the skeletons pulse forever,
  // so pump frames instead of settling.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pump(const Duration(milliseconds: 80));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('discover header and search box stay fixed while the feed scrolls',
      (tester) async {
    _phoneSurface(tester);
    await _pumpHome(tester);

    // "发现" appears twice (header title + bottom-nav label); the header is
    // first in tree order.
    final title = find.text('发现').first;
    final search = find.text('搜索歌曲、歌手、专辑');
    final quick = find.text('每日推荐');
    expect(search, findsOneWidget);
    expect(quick, findsOneWidget);

    final titleTop = tester.getTopLeft(title).dy;
    final searchTop = tester.getTopLeft(search).dy;
    final heroTop = tester.getTopLeft(find.byType(HeroCard)).dy;

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -160));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final offset =
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    expect(offset, greaterThan(100));

    // Fixed: the title and the search box did not move a pixel.
    expect(tester.getTopLeft(title).dy, titleTop);
    expect(tester.getTopLeft(search).dy, searchTop);
    // The feed moved by exactly the offset the gesture produced.
    expect(heroTop - tester.getTopLeft(find.byType(HeroCard)).dy, offset);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'home_fixed_header.png');
  });

  testWidgets('feed scrolls past the hero without clipping under the search box',
      (tester) async {
    _phoneSurface(tester);
    await _pumpHome(tester);

    // Scroll far enough that the hero card has left the viewport.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('酷我热歌榜'), findsOneWidget);
    // The fixed area never lets content slide underneath it: the search box
    // keeps its original position.
    expect(tester.getTopLeft(find.text('搜索歌曲、歌手、专辑')).dy,
        lessThan(tester.getTopLeft(find.byType(CustomScrollView)).dy + 8));
    expect(tester.takeException(), isNull);
  });
}
