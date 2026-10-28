import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicplayer/models/music_collection.dart';
import 'package:musicplayer/models/song.dart';
import 'package:musicplayer/screens/toplists_screen.dart';
import 'package:musicplayer/services/api_service.dart';
import 'package:musicplayer/state/app_settings.dart';
import 'package:musicplayer/state/player_state.dart';
import 'package:musicplayer/theme.dart';
import 'package:musicplayer/widgets/chart_card.dart';
import 'package:provider/provider.dart';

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

const _captureKey = ValueKey('toplists-capture');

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

Song _song(String title, String artist) =>
    Song(id: title, title: title, artist: artist, platform: '酷我音乐网');

/// Serves two groups so the filter and the batched previews can be observed.
class _FakeApi extends ApiService {
  _FakeApi({
    required this.groups,
    required this.charts,
    required this.tracks,
  });

  final List<String> groups;
  final Map<String, List<MusicCollection>> charts;
  final Map<String, List<Song>> tracks;

  /// Chart ids whose detail was requested, in order.
  final List<String> previewCalls = [];

  @override
  Future<List<String>> fetchToplistGroups(String platform) async => groups;

  @override
  Future<List<MusicCollection>> fetchToplistGroup(
          String platform, String group) async =>
      charts[group] ?? const [];

  @override
  Future<List<Song>> fetchCollectionDetail(
    String endpoint,
    String platform,
    String id, {
    String src = '',
  }) async {
    previewCalls.add(id);
    return tracks[id] ?? const [];
  }
}

_FakeApi _fake() => _FakeApi(
      groups: const ['官方榜', '特色榜'],
      charts: {
        '官方榜': [
          _chart('a', '酷我热歌榜', 521000),
          _chart('b', '酷我飙升榜', 310000),
          _chart('c', '酷我新歌榜', 180000),
        ],
        '特色榜': [
          _chart('d', '电子音乐榜', 90000),
          _chart('e', '摇滚榜', 70000),
        ],
      },
      tracks: {
        'a': [
          _song('晴天', '周杰伦'),
          _song('稻香', '周杰伦'),
          _song('七里香', '周杰伦'),
        ],
        'b': [
          _song('起风了', '买辣椒也用券'),
          _song('光年之外', '邓紫棋'),
          _song('漠河舞厅', '柳爽'),
        ],
        'c': [
          _song('如果呢', '郑润泽'),
          _song('罗生门', '梨冻紧'),
          _song('晚风心里吹', '阿梨粤'),
        ],
        'd': [
          _song('Faded', 'Alan Walker'),
          _song('Alone', 'Marshmello'),
          _song('Sunburst', 'Tobu'),
        ],
        'e': [
          _song('Lemon', '米津玄师'),
          _song('海阔天空', 'Beyond'),
          _song('Hotel California', 'Eagles'),
        ],
      },
    );

Widget _host(_FakeApi api,
    {Brightness brightness = Brightness.light, double textScale = 1.0}) {
  AppColors.apply(brightness);
  final player = PlayerState(api);
  return MultiProvider(
    providers: [
      Provider<ApiService>.value(value: api),
      ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
      ChangeNotifierProvider<PlayerState>.value(value: player),
    ],
    child: MaterialApp(
      theme: buildTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: _captureKey,
        child: ToplistsScreen(api: api, platform: '酷我音乐网'),
      ),
    ),
  );
}

void _phoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Pumps enough frames for the group request and the preview batch to land.
Future<void> _settleData(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pump(const Duration(milliseconds: 80));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('charts show the top three songs and filter by group',
      (tester) async {
    _phoneSurface(tester);
    final api = _fake();
    await tester.pumpWidget(_host(api));
    await _settleData(tester);

    expect(find.text('排行榜'), findsOneWidget);
    expect(find.text('官方榜'), findsOneWidget);
    expect(find.text('特色榜'), findsOneWidget);
    // Only the active group builds its cards.
    expect(find.byType(ChartCard), findsNWidgets(3));
    // Rank, song and artist of the first chart's first row.
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('周杰伦'), findsWidgets);
    // One preview request per chart, in order, at most one batch up front.
    expect(api.previewCalls, ['a', 'b', 'c']);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'toplist_page_light');

    await tester.tap(find.text('特色榜'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.byType(ChartCard), findsNWidgets(2));
    expect(find.text('电子音乐榜'), findsOneWidget);
    expect(find.text('Lemon'), findsOneWidget);
    expect(api.previewCalls, ['a', 'b', 'c', 'd', 'e']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toplist page holds up in dark mode', (tester) async {
    _phoneSurface(tester);
    final api = _fake();
    await tester.pumpWidget(_host(api, brightness: Brightness.dark));
    await _settleData(tester);
    expect(find.text('晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'toplist_page_dark');
  });

  testWidgets('chart cards survive the largest font scale', (tester) async {
    _phoneSurface(tester);
    await tester.pumpWidget(_host(_fake(), textScale: 1.4));
    await _settleData(tester);
    // Cards grow with the scaler instead of clipping the third song row.
    expect(find.text('七里香'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
