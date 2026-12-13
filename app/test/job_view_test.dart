import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/core/board.dart';
import 'package:switchboard/core/hub.dart';
import 'package:switchboard/skins/skins.dart';
import 'package:switchboard/widgets/job_view.dart';

final int _now = DateTime.now().millisecondsSinceEpoch;

Map<String, dynamic> sample(String state) {
  final fin = state == 'finished', ask = state == 'needs_you', bad = state == 'problem';
  String st(int i) => fin || i < 2 || (ask && i < 4) ? 'done' : (i == 2 ? (bad ? 'failed' : 'working') : (ask && i == 4 ? 'working' : 'todo'));
  return {
    'pane': '%7',
    'goal': 'Fix the double shadow in Luna',
    'percent': fin ? 100 : (ask ? 88 : (bad ? 44 : 55)),
    'closed': fin,
    'steps': [
      for (final (i, t) in ['Find the cause', 'Write the fix', 'Test the fix', 'Second check by another helper', 'Your approval'].indexed)
        {'title': t, 'state': st(i), if (i == 0) 'note': 'The light was drawn twice', if (i == 2 && bad) 'note': 'The shadow still shows twice at night. I am trying once more.', if (i == 2) 'part': 1, if (i == 2) 'parts': 2},
    ],
    'updates': [
      {'ts': _now - 900000, 'text': 'The job is split into 5 steps'},
      {'ts': _now - 120000, 'text': 'The daytime test passed.'},
    ],
    'helpers': [
      {'host': 'Desk', 'chat': '@3', 'name': 'test in daylight', 'state': 'done'},
      {'host': 'Server', 'chat': '@4', 'name': 'test at night', 'state': bad ? 'trouble' : 'working'},
    ],
    'questions': [
      if (ask) {'id': 'q1', 'ts': _now, 'text': 'The shadow fix works. Shall I add it to Luna?', 'options': ['Yes, add it', 'Not yet'], 'state': 'open'},
      {'id': 'q0', 'ts': 2, 'text': 'Old one', 'options': [], 'state': 'answered'},
    ],
    if (fin) 'result': {'done': 'The double shadow is gone, day and night.'},
    'view': {
      'state': state,
      'now': fin ? 'The job is finished' : (ask ? 'Waiting for your answer' : 'Test the fix (1 of 2 finished)'),
      'left': [if (!fin && !ask) ...['Second check by another helper', 'Your approval']],
      'latest': 'The daytime test passed.',
      'latest_ts': _now - 120000,
      if (state == 'working') ...{'eta_min': 10, 'eta_max': 20},
      'minutes': 41,
    },
  };
}

Session chat({String status = 'working', String last = ''}) =>
    Session.fromJson({'id': '@7', 'pane': '%7', 'name': 'Goblin', 'status': status, 'last': last});

Widget app(Skin skin, Board? b, {Session? s, GlobalKey? shot, void Function()? onWork}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: skin.theme,
      home: RepaintBoundary(
          key: shot,
          child: Scaffold(body: JobView(chat: s ?? chat(), board: b, skin: skin, onAsk: () {}, onWorkChat: onWork ?? () {}))),
    );

void main() {
  test('the board in words', () {
    final b = Board.fromJson(sample('working'))!;
    expect(b.leftText, 'Second check by another helper, then your approval');
    expect(b.timeText, 'About 10 to 20 minutes left');
    expect(b.steps[2].detail, '1 of 2 finished');
    final f = Board.fromJson(sample('finished'))!;
    expect((f.timeText, f.leftText, f.openQuestions.length), ('It took 41 minutes', 'Nothing else', 0));
    final e = Board.fromJson(sample('ended'))!;
    expect((e.stateText, e.timeText), ('Ended, not all done', 'It took 41 minutes'));
    expect(Board.fromJson(sample('problem'))!.trouble, contains('Server'));
    expect(Board.fromJson({'pane': '%1', 'steps': []}), isNull, reason: 'a Goblin before 0.8.0');
    expect(minutesText(65), '1 h 5 min');
    final now = DateTime(2026, 12, 3, 12);
    expect(agoText(now.subtract(const Duration(seconds: 10)), now), 'just now');
    expect(agoText(now.subtract(const Duration(minutes: 2)), now), '2 min ago');
    expect(agoText(DateTime(2026, 11, 29), now), 'Nov 29');
  });

  testWidgets('the card answers how far, what now, what is left; the rest only under details', (t) async {
    t.view.physicalSize = const Size(400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var work = 0;
    await t.pumpWidget(app(skins.first, Board.fromJson(sample('working')), onWork: () => work++));
    expect(find.text('55%'), findsOneWidget);
    expect(find.text('Test the fix (1 of 2 finished)'), findsOneWidget);
    expect(find.text('2 min ago: The daytime test passed.'), findsOneWidget);
    expect(find.text('Find the cause'), findsNothing);
    expect(find.textContaining('Server'), findsNothing);
    await t.tap(find.text('Show details'));
    await t.pump();
    expect(find.text('Find the cause'), findsOneWidget);
    expect(find.textContaining('test at night'), findsOneWidget);
    await t.tap(find.text('Open the work chat'));
    expect(work, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a question shows its answers and takes a note', (t) async {
    t.view.physicalSize = const Size(400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(skins.first, Board.fromJson(sample('needs_you'))));
    expect(find.widgetWithText(FilledButton, 'Yes, add it'), findsOneWidget);
    expect(find.text('Old one'), findsNothing);
    await t.tap(find.text('Add a note'));
    await t.pump();
    final send = find.widgetWithText(OutlinedButton, 'Send only the note');
    expect(t.widget<OutlinedButton>(send).onPressed, isNull);
    await t.enterText(find.byType(TextField), 'after the release');
    await t.pump();
    expect(t.widget<OutlinedButton>(send).onPressed, isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no job yet, and a reply', (t) async {
    await t.pumpWidget(app(skins.first, null, s: chat(status: 'done', last: 'Desk is **free** now.')));
    expect(find.text('Ready for a job'), findsOneWidget);
    expect(find.text('Desk is free now.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('every skin and size without overflow (JOB_SHOTS=dir saves pictures)', (t) async {
    final dir = Platform.environment['JOB_SHOTS'];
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
      for (final (w, h) in [(320.0, 900.0), (1100.0, 800.0)]) {
        for (final st in ['working', 'needs_you', 'problem', 'finished']) {
          t.view.physicalSize = Size(dir != null && w == 320 ? 390 : w, h);
          final key = GlobalKey();
          await t.pumpWidget(app(skin, Board.fromJson(sample(st)), shot: key, s: chat(status: st == 'finished' ? 'done' : 'working')));
          await t.pump(const Duration(milliseconds: 300));
          expect(t.takeException(), isNull, reason: '${skin.id} $st $w');
          if (dir != null && ['cli', 'miko', 'cyberpunk'].contains(skin.id)) {
            await t.runAsync(() async {
              final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
              final png = await img.toByteData(format: ui.ImageByteFormat.png);
              File('$dir/${skin.id}-${w.toInt()}-$st.png').writeAsBytesSync(png!.buffer.asUint8List());
            });
          }
        }
      }
    }
    await t.pumpWidget(const SizedBox());
  });
}
