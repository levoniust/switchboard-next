import 'package:flutter_test/flutter_test.dart';
import 'package:switchboard/core/api.dart';
import 'package:switchboard/core/hub.dart';

const _s = Server(name: 'x', hosts: ['1.2.3.4:8200'], pin: 'aa', id: 'h');

void main() {
  test('launchers parse from the bridge and fall back for unknown kinds', () {
    final h = NodeLink(_s);
    expect(h.launchers.map((l) => l.kind), ['claude', 'pi', 'shell']);
    h.launchers = [
      Launcher.fromJson({'kind': 'agent-b', 'label': 'Agent B', 'name': 'b', 'claude': true, 'accent': 2, 'icon': 'spark'}),
      Launcher.fromJson({'kind': 'shell', 'claude': false}),
    ];
    expect(h.launcher('agent-b').label, 'Agent B');
    expect(h.launcher('agent-b').accent, 2);
    expect(h.launcher('shell').claude, false);
    final unknown = h.launcher('old-kind');
    expect(unknown.label, 'old-kind');
    expect(unknown.claude, true);
  });

  test('Session.isClaude follows the launcher', () {
    final h = NodeLink(_s);
    h.launchers = [Launcher.fromJson({'kind': 'tool', 'claude': false})];
    expect(Session.fromJson({'id': '1', 'kind': 'tool'}).isClaude, false);
    expect(Session.fromJson({'id': '2', 'kind': 'shell'}).isClaude, false);
    expect(Session.fromJson({'id': '3', 'kind': 'agent'}).isClaude, true);
  });

  // Goblin 0.5.0: a Claude account that can't be used right now
  test('launcher health: limit until a time, login, and an expired limit', () {
    final soon = DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String();
    final past = DateTime.now().subtract(const Duration(minutes: 1)).toUtc().toIso8601String();
    final lim = Launcher.fromJson({'kind': 'claude', 'health': {'state': 'limited', 'until': soon, 'detail': "You've hit your 5-hour limit"}});
    expect(lim.unavailable, true);
    expect(lim.health!.summary, startsWith('usage limit until '));
    final login = Launcher.fromJson({'kind': 'claude', 'health': {'state': 'login', 'detail': 'Please run /login'}});
    expect(login.unavailable, true);
    expect(login.health!.summary, 'needs login');
    expect(Launcher.fromJson({'kind': 'claude', 'health': {'state': 'limited', 'until': past}}).unavailable, false);
    expect(Launcher.fromJson({'kind': 'claude'}).unavailable, false);
    expect(Launcher.fromJson({'kind': 'claude'}).health, isNull);
  });
}
