import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicplayer/models/music_collection.dart';
import 'package:musicplayer/screens/sheets_screen.dart';
import 'package:musicplayer/services/api_service.dart';
import 'package:musicplayer/state/app_settings.dart';
import 'package:musicplayer/state/library_state.dart';
import 'package:musicplayer/state/player_state.dart';
import 'package:musicplayer/theme.dart';
import 'package:musicplayer/widgets/cover_image.dart';
import 'package:musicplayer/widgets/discover_cards.dart';
import 'package:provider/provider.dart';

/// Real CJK + icon faces, otherwise every glyph in a captured PNG is a box.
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

const _captureKey = ValueKey('sheets-capture');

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

/// Serves canned pages so the browse page can be exercised without a network.
class _FakeApi extends ApiService {
  _FakeApi(this.pages);

  final List<List<MusicCollection>> pages;

  /// Pages requested, in order.
  final List<int> calls = [];

  @override
  Future<Paged<MusicCollection>> fetchSheets(String platform, int page) async {
    calls.add(page);
    if (page > pages.length) return Paged(const [], true);
    return Paged(pages[page - 1], page >= pages.length);
  }
}

MusicCollection _sheet(String id) => MusicCollection(
      id: id,
      title: '歌单 $id',
      platform: '酷我音乐网',
    );

List<MusicCollection> _page(String prefix) =>
    [for (var i = 0; i < 8; i++) _sheet('$prefix$i')];

void main() {
  setUpAll(_loadFonts);

  testWidgets('song list page loads page 1 then pages on scroll',
      (tester) async {
    AppColors.apply(Brightness.light);
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeApi([_page('a'), _page('b')]);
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
          home: RepaintBoundary(
            key: _captureKey,
            child: SheetsScreen(api: api, platform: 'kw'),
          ),
        ),
      ),
    );
    // The skeleton pulses forever, so pump frames instead of settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(api.calls, [1]);
    expect(find.text('歌单 a0'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Square covers: a stretched artwork is the first thing that looks wrong
    // in a playlist grid.
    final tile = find.byType(SheetTileCard).first;
    final cover =
        find.descendant(of: tile, matching: find.byType(CoverImage)).first;
    final coverSize = tester.getSize(cover);
    expect(coverSize.height, closeTo(coverSize.width, 1.5));

    await _capture(tester, 'sheets_page_light');

    // Scrolling near the bottom asks for the next page.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(api.calls, [1, 2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seeded playlist page paints before the refresh lands',
      (tester) async {
    AppColors.apply(Brightness.light);
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeApi([_page('a')]);
    final player = PlayerState(api);
    final seed = [_sheet('seed')];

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
          home: SheetsScreen(api: api, platform: 'kw', initialItems: seed),
        ),
      ),
    );
    // First frame: the seeded playlist is already on screen, no skeleton.
    expect(find.text('歌单 seed'), findsOneWidget);
    expect(api.calls, [1]);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('歌单 seed'), findsNothing);
    expect(find.text('歌单 a0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist page holds up in dark mode', (tester) async {
    AppColors.apply(Brightness.dark);
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeApi([_page('a')]);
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
          theme: buildTheme(Brightness.dark),
          home: RepaintBoundary(
            key: _captureKey,
            child: SheetsScreen(api: api, platform: '酷我音乐网'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'sheets_page_dark');
  });

  testWidgets('playlist head survives the largest font scale', (tester) async {
    AppColors.apply(Brightness.light);
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeApi([_page('a')]);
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: SheetsScreen(api: api, platform: 'kw'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('歌单 a0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
