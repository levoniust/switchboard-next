import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/core/ranking.dart';
import 'package:switchboard/screens/ranking_screen.dart';
import 'package:switchboard/skins/skins.dart';

Ranking sample() => Ranking.fromJson(jsonDecode(File('test/fixtures/ranking.json').readAsStringSync()) as Map<String, dynamic>);

Map<String, dynamic> testsNow({bool paused = false, bool running = true, String problem = ''}) => {
      'v': 1, 'running': running, 'paused': paused, 'bench': {'ok': true, 'problem': problem},
      'now': {'id': 'new-pi-x', 'model': 'Brand New 12B', 'pc': 'GamingPC', 'task': 'Cron times (program from rules)', 'started': DateTime.now().millisecondsSinceEpoch - 130000},
      'items': [
        {'id': 'qwen4-opencode12k-powerhouse', 'model': 'Qwen4 35B-A3B', 'pc': 'Powerhouse', 'program': 'OpenCode', 'state': 'done', 'note': '', 'done': 15, 'total': 15},
        {'id': 'gptoss20b-pi-surface', 'model': 'gpt-oss-20b', 'pc': 'Surface', 'program': 'Pi', 'state': 'waiting', 'note': 'Waits: Surface is off or not connected.', 'done': 5, 'total': 15},
        {'id': 'new-pi-x', 'model': 'Brand New 12B', 'pc': 'GamingPC', 'program': 'Pi', 'state': 'testing', 'note': '', 'done': 2, 'total': 15},
        {'id': 'bad-pi-r', 'model': 'Broken 7B with quite a long name Q4_K_XL', 'pc': 'Laptop', 'program': 'Pi', 'state': 'problem', 'note': 'The model stopped answering (503 from None: out of memory).', 'done': 0, 'total': 15},
      ],
    };

Widget app(Skin skin, Future<Ranking> Function() load, {GlobalKey? shot, Future<ModelTests?> Function()? tests, Future<void> Function({bool? paused, String? again})? press}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: skin.theme,
      home: RepaintBoundary(key: shot, child: RankingScreen(skin: skin, load: load, tests: tests ?? () async => null, press: press)),
    );

void main() {
  test('reads the saved scores; missing or odd fields do no harm', () {
    final r = sample();
    expect(r.current.first.model, 'Claude Opus 5.5');
    expect(r.earlier.length, 2);
    expect(r.current.any((m) => m.old), isFalse);
    final odd = Ranking.fromJson({'models': [{'rating': 900}, {'model': 'b', 'rating': 1200.0, 'tasks': null}]});
    expect(odd.models.map((m) => m.rating), [1200, 900]);
    expect(Ranking.fromJson({}).models, isEmpty);
  });

  testWidgets('tap a model for its jobs; a failed reload keeps the list', (t) async {
    t.view.physicalSize = const Size(400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var fail = false;
    await t.pumpWidget(app(skins.first, () async => fail ? throw 'offline' : sample()));
    await t.pumpAndSettle();
    expect(find.text('2. Qwen4 35B-A3B'), findsOneWidget);
    expect(find.text('passed 12 of 15'), findsOneWidget);
    expect(find.textContaining('Early numbers'), findsOneWidget);
    expect(find.text('Full sheet (hard puzzle)'), findsNothing);
    await t.tap(find.text('2. Qwen4 35B-A3B'));
    await t.pump();
    expect(find.text('Full sheet (hard puzzle)'), findsOneWidget);
    expect(find.text('0 of 3 · 44 min'), findsOneWidget);
    fail = true;
    await t.tap(find.byTooltip('Load again'));
    await t.pumpAndSettle();
    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.text('2. Qwen4 35B-A3B'), findsOneWidget);
  });

  testWidgets('nothing reachable says so; an empty ranking does not crash', (t) async {
    await t.pumpWidget(app(skins.first, () async => throw 'No computer with a model ranking is reachable right now.'));
    await t.pumpAndSettle();
    expect(find.textContaining('No computer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(skins.first, () async => Ranking.fromJson({})));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  test('one clear line for each state of the tests', () {
    String line(Map<String, dynamic> j) => ModelTests.fromJson(j).line;
    expect(line(testsNow()), contains('Testing now: Brand New 12B on GamingPC: Cron times'));
    expect(line(testsNow(paused: true)), startsWith('Paused'));
    expect(line(testsNow(running: false)), contains('not running'));
    expect(line(testsNow(problem: 'No disk space.')), contains('No disk space.'));
    expect(line({...testsNow(), 'now': null}), contains('when a computer is free'));
    expect(line({'items': []}), contains('a new one is tested by itself'));
    expect(ModelTests.fromJson(testsNow()).open.map((i) => i.state), ['problem', 'testing', 'waiting']);
  });

  testWidgets('the buttons: pause, test again for a problem and for a finished model', (t) async {
    t.view.physicalSize = const Size(400, 2800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final pressed = <String>[];
    var paused = false;
    Future<ModelTests?> look() async => ModelTests.fromJson(testsNow(paused: paused));
    await t.pumpWidget(app(skins.first, () async => sample(), tests: look, press: ({bool? paused, String? again}) async => pressed.add('$paused $again')));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('could not be tested'), findsOneWidget);
    await t.tap(find.text('Test again'));
    await t.pump();
    paused = true;
    await t.tap(find.byType(Switch));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Paused.'), findsOneWidget);
    await t.tap(find.text('2. Qwen4 35B-A3B'));
    await t.pump();
    await t.tap(find.text('Test again').last);
    await t.pump();
    expect(pressed, ['null bad-pi-r', 'true null', 'null qwen4-opencode12k-powerhouse']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('every skin and size without overflow (RANK_SHOTS=dir saves pictures)', (t) async {
    final dir = Platform.environment['RANK_SHOTS'];
    if (dir != null) {
      await t.runAsync(() async {
        for (final (f, p) in [('JetBrainsMono', 'assets/fonts/JetBrainsMono.ttf'), ('Roboto', Platform.environment['ROBOTO'] ?? ''), ('MaterialIcons', Platform.environment['ICONS'] ?? '')]) {
          if (p.isNotEmpty) await (FontLoader(f)..addFont(File(p).readAsBytes().then((b) => ByteData.view(b.buffer)))).load();
        }
      });
    }
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    for (final skin in skins) {
      for (final (w, h) in [(320.0, 1100.0), (1100.0, 900.0)]) {
        t.view.physicalSize = Size(dir != null && w == 320 ? 390 : w, h);
        final key = GlobalKey();
        await t.pumpWidget(app(skin, () async => sample(), shot: key, tests: () async => ModelTests.fromJson(testsNow())));
        await t.pump(const Duration(milliseconds: 50));
        await t.pump(const Duration(milliseconds: 50));
        if (find.text('2. Qwen4 35B-A3B').hitTestable().evaluate().isNotEmpty) await t.tap(find.text('2. Qwen4 35B-A3B'));
        await t.pump(const Duration(milliseconds: 400));
        expect(t.takeException(), isNull, reason: '${skin.id} $w');
        if (dir != null) {
          await t.runAsync(() async {
            final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
            final b = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$dir/${skin.id}-${w.round()}.png').writeAsBytesSync(b!.buffer.asUint8List());
          });
        }
        await t.pumpWidget(const SizedBox());
      }
    }
  });
}
