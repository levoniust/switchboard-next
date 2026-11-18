import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:switchboard/core/crash_log.dart';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('crashlog');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File log() => File('${tmp.path}${Platform.pathSeparator}dart.log');

  test('errors are written with their stack; a repeating error is counted, not repeated', () async {
    await CrashLog.init(overrideDir: tmp, hooks: false);
    CrashLog.record('Flutter error', StateError('boom'), StackTrace.current, context: 'while testing');
    CrashLog.record('Flutter error', StateError('boom'), StackTrace.current);
    CrashLog.record('Flutter error', StateError('boom'), StackTrace.current);
    CrashLog.record('Uncaught error', 'other', null);
    final text = log().readAsStringSync();
    expect(text, contains('start'));
    expect(text, contains('Flutter error: Bad state: boom'));
    expect(text, contains('context: while testing'));
    expect(text, contains('crash_log_test.dart')); // the stack
    expect('Bad state: boom'.allMatches(text).length, 1);
    expect(text, contains('repeated 2 more times'));
    expect(text, contains('Uncaught error: other'));
    expect(CrashLog.tail(lines: 1), contains('Uncaught error: other'));
  });

  test('a big log is moved aside at start', () async {
    log().writeAsStringSync('x' * (CrashLog.maxBytes + 1));
    await CrashLog.init(overrideDir: tmp, hooks: false);
    expect(File('${tmp.path}${Platform.pathSeparator}dart.old.log').existsSync(), isTrue);
    expect(log().lengthSync(), lessThan(1000));
  });

  test('newest crash report is reported once', () async {
    await CrashLog.init(overrideDir: tmp, hooks: false);
    expect(await CrashLog.takeNewCrash(), isNull);
    File('${tmp.path}/crash-20261117-100000.txt').writeAsStringSync('old');
    File('${tmp.path}/crash-20261117-210405.txt').writeAsStringSync('new');
    File('${tmp.path}/crash-20261117-210405.dmp').writeAsStringSync('dump');
    expect(CrashLog.crashReports().map((f) => f.uri.pathSegments.last),
        ['crash-20261117-210405.txt', 'crash-20261117-100000.txt']);
    expect((await CrashLog.takeNewCrash())?.readAsStringSync(), 'new');
    expect(await CrashLog.takeNewCrash(), isNull); // already told
  });
}
