import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/core/api.dart';
import 'package:switchboard/core/hub.dart';
import 'package:switchboard/core/network.dart';
import 'package:switchboard/screens/add_computer.dart';

final _line = AddLine.fromJson({
  'code': 'k7qm-2xpd',
  'windows': 'irm https://goblin.example.com/k7qm-2xpd | iex',
  'linux': 'curl -fsSL https://goblin.example.com/k7qm-2xpd | sh',
  'expires': DateTime(2026, 12, 16, 9, 30).millisecondsSinceEpoch,
});

void main() {
  Widget host(Future<AddLine> Function() f, Fleet fleet) => MaterialApp(home: Scaffold(body: AddComputer(request: f, fleet: fleet)));

  testWidgets('shows both lines, copies one, and says when the computer is in', (t) async {
    final copied = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
      return null;
    });
    final fleet = Fleet()
      ..net.net = 'g'
      ..net.selfId = 'phone'
      ..net.events = [
        {'t': 'add', 'kind': 'host', 'id': 'g', 'name': 'desktop', 'pin': 'p1', 'by': 'g'},
      ];
    await t.binding.setSurfaceSize(const Size(360, 780));
    await t.pumpWidget(host(() async => _line, fleet));
    await t.pumpAndSettle();
    expect(find.text(_line.windows), findsOneWidget);
    expect(find.text(_line.linux), findsOneWidget);
    expect(find.textContaining('9:30'), findsOneWidget);
    await t.tap(find.byTooltip('Copy the Windows line'));
    expect(copied, [_line.windows]);
    fleet.net.events.add({'t': 'add', 'kind': 'host', 'id': 'n', 'name': 'laptop', 'pin': 'p2', 'by': 'g'});
    fleet.notifyListeners();
    await t.pump();
    expect(find.text('laptop is in your network.'), findsOneWidget);
    expect(find.textContaining('desktop is in'), findsNothing);
    expect(find.text(_line.windows), findsNothing); // that line is used up
    await t.tap(find.text('Add another'));
    await t.pumpAndSettle();
    expect(find.text(_line.windows), findsOneWidget);
    expect(find.textContaining('is in your network'), findsNothing);
  });

  testWidgets('a failure says why and can be tried again', (t) async {
    var n = 0;
    await t.pumpWidget(host(() async => n++ == 0 ? throw ApiException(503, 'the private network is not connected right now') : _line, Fleet()));
    await t.pumpAndSettle();
    expect(find.textContaining('not connected right now'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text(_line.windows), findsOneWidget);
  });
}
