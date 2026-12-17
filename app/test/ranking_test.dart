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

Widget app(Skin skin, Future<Ranking> Function() load, {GlobalKey? shot}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: skin.theme,
      home: RepaintBoundary(key: shot, child: RankingScreen(skin: skin, load: load)),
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
        await t.pumpWidget(app(skin, () async => sample(), shot: key));
        await t.pump(const Duration(milliseconds: 50));
        await t.pump(const Duration(milliseconds: 50));
        await t.tap(find.text('2. Qwen4 35B-A3B'));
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
