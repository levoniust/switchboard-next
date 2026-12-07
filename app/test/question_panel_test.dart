import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/core/api.dart';
import 'package:switchboard/core/hub.dart';
import 'package:switchboard/skins/skins.dart';
import 'package:switchboard/widgets/action_bar.dart';

// A computer with no addresses: the panel's refresh of the alert fails fast and it keeps what it was given.
const _s = Server(name: 'pc', hosts: [], pin: 'aa', id: 'h1');

Map<String, dynamic> _alert({List<Map<String, dynamic>>? questions, String type = 'question'}) => {
      'id': 7,
      'pane': '%1',
      'type': type,
      'title': 'Has 3 questions',
      'body': 'Pick a color',
      'state': 'open',
      'options': [],
      'questions': ?questions,
    };

final _three = [
  {
    'header': 'Color',
    'question': 'Pick a color',
    'other': true,
    'options': [
      {'key': '1', 'label': 'Red', 'detail': 'warm'},
      {'key': '2', 'label': 'Green'},
      {'key': '3', 'label': 'Blue'},
      {'key': '4', 'label': 'Yellow'},
    ],
  },
  {
    'header': 'Size',
    'question': 'Pick a size',
    'options': [
      {'key': '1', 'label': 'Small'},
      {'key': '2', 'label': 'Large'},
    ],
  },
  {
    'header': 'Extras',
    'question': 'Which extras?',
    'multi': true,
    'options': [
      {'key': '1', 'label': 'Cheese'},
      {'key': '2', 'label': 'Bacon'},
      {'key': '3', 'label': 'Onion'},
    ],
  },
];

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  test('alerts carry every question; answers encode picks and typed text', () {
    final a = Alert.fromJson(_alert(questions: _three));
    expect(a.questions.length, 3);
    expect(a.questions[0].options.length, 4);
    expect(a.questions[0].options[0].detail, 'warm');
    expect(a.questions[0].other, true);
    expect(a.questions[2].multi, true);
    expect(QAnswer({3, 1}).toJson(), {'pick': [1, 3]});
    expect(QAnswer({}, '  Bruno ').toJson(), {'text': 'Bruno'});
    expect(QAnswer().given, false);
    expect(Alert.fromJson(_alert()).questions, isEmpty); // Goblin before 0.6.0
  });

  testWidgets('every question and every choice shows; Send waits until all are answered', (t) async {
    final node = NodeLink(_s)..features = ['questions'];
    final a = Alert.fromJson(_alert(questions: _three), node);
    await t.pumpWidget(_host(ActionBar(alert: a, skin: skins.first)));
    await t.pump(const Duration(seconds: 3));

    for (final l in ['Pick a color', 'Pick a size', 'Which extras?', 'Red', 'Green', 'Blue', 'Yellow', 'Small', 'Large',
        'Cheese', 'Bacon', 'Onion', 'warm']) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    expect(find.text('0 of 3 answered'), findsOneWidget);
    final send = find.widgetWithText(FilledButton, 'Send all 3 answers');
    expect(t.widget<FilledButton>(send).onPressed, isNull);

    await t.tap(find.text('Green'));
    await t.tap(find.text('Large'));
    await t.pump();
    expect(find.text('2 of 3 answered'), findsOneWidget);
    expect(t.widget<FilledButton>(send).onPressed, isNull);
    await t.ensureVisible(find.text('Onion'));
    await t.tap(find.text('Cheese'));
    await t.tap(find.text('Onion'));
    await t.pump();
    expect(find.text('3 of 3 answered'), findsOneWidget);
    expect(t.widget<FilledButton>(send).onPressed, isNotNull);
  });

  testWidgets('an older Goblin keeps the old buttons', (t) async {
    final node = NodeLink(_s); // no 'questions' feature
    final a = Alert.fromJson({..._alert(), 'options': [
      {'key': '1', 'label': 'Yes'},
      {'key': '2', 'label': 'No'},
    ]}, node);
    await t.pumpWidget(_host(ActionBar(alert: a, skin: skins.first)));
    await t.pump(const Duration(seconds: 3));
    expect(find.widgetWithText(FilledButton, 'Yes'), findsOneWidget);
    expect(find.textContaining('answered'), findsNothing);
  });

  testWidgets('the chat list: several questions open the chat', (t) async {
    final node = NodeLink(_s)..features = ['questions'];
    var opened = false;
    final a = Alert.fromJson(_alert(questions: _three), node);
    await t.pumpWidget(_host(ActionBar(alert: a, skin: skins.first, compact: true, onOpen: () => opened = true)));
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.text('Answer 3 questions'));
    expect(opened, true);
  });
}
