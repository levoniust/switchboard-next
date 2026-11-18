import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Error and crash log (2026-11-17: the Windows app closed on every resize and left no trace).
///
/// Everything stays on this device, in one folder:
/// - Windows: `%LOCALAPPDATA%\Switchboard\logs`. The native runner (windows/runner/crash_log.cpp) writes
///   `switchboard.log` (window events), `engine.log` (engine output) and `crash-<time>.txt` + `.dmp` there.
/// - Phone: the app's support folder `/logs` (Dart errors only; Android keeps native crashes in its own log).
///
/// This file adds `dart.log`: Flutter framework errors and uncaught Dart errors with their stack. On Windows each
/// error is also sent as one line to the native log, so a crash report lists the Dart errors right before it.
class CrashLog {
  CrashLog._();

  static Directory? dir;
  static File? _file;
  static const maxBytes = 1 << 20; // dart.log is moved to dart.old.log at start when bigger
  static const _seenKey = 'crashLog.seenReport';
  static const _native = MethodChannel('switchboard/window');

  static String? _lastMsg;
  static int _repeats = 0;

  /// [overrideDir] and [hooks] = false are for tests (flutter_test checks that FlutterError.onError is restored).
  static Future<void> init({Directory? overrideDir, bool hooks = true}) async {
    try {
      final d = overrideDir ?? await _defaultDir();
      await d.create(recursive: true);
      final f = File('${d.path}${Platform.pathSeparator}dart.log');
      if (f.existsSync() && f.lengthSync() > maxBytes) {
        f.renameSync('${d.path}${Platform.pathSeparator}dart.old.log');
      }
      dir = d;
      _file = f;
    } catch (_) {
      dir = null; // no log folder: the app still runs, it just records nothing
      _file = null;
      return;
    }
    if (hooks) {
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        record('Flutter error', details.exception, details.stack, context: details.context?.toString());
        previous?.call(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        record('Uncaught error', error, stack);
        return true; // recorded; keep the app running (same as before, when it was only printed)
      };
    }
    note('start');
  }

  static Future<Directory> _defaultDir() async {
    final local = Platform.isWindows ? Platform.environment['LOCALAPPDATA'] : null;
    if (local != null && local.isNotEmpty) return Directory('$local\\Switchboard\\logs');
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}logs');
  }

  static String _now() => DateTime.now().toIso8601String().replaceFirst('T', ' ');

  static void _write(String text) {
    try {
      _file?.writeAsStringSync(text, mode: FileMode.append, flush: true);
    } catch (_) {
      // a full disk or a locked file must never become a second error
    }
  }

  /// One event line (no stack).
  static void note(String msg) => _write('${_now()} $msg\n');

  /// An error with its stack. The same message repeating (an overflow error on every frame) is written once and
  /// then counted.
  static void record(String kind, Object error, StackTrace? stack, {String? context}) {
    final msg = '$kind: $error';
    if (msg == _lastMsg) {
      _repeats++;
      return;
    }
    if (_repeats > 0) _write('${_now()} (previous error repeated $_repeats more times)\n');
    _lastMsg = msg;
    _repeats = 0;
    final b = StringBuffer('${_now()} $msg\n');
    if (context != null) b.writeln('  context: $context');
    if (stack != null) {
      for (final line in stack.toString().trimRight().split('\n').take(40)) {
        b.writeln('  $line');
      }
    }
    _write(b.toString());
    if (!kIsWeb && Platform.isWindows) {
      final one = msg.replaceAll(RegExp(r'\s+'), ' ');
      unawaited(_native.invokeMethod('log', one.length > 180 ? '${one.substring(0, 180)}…' : one).catchError((_) {}));
    }
  }

  /// Native crash reports in [dir], newest first (Windows only; empty elsewhere).
  static List<File> crashReports() {
    final d = dir;
    if (d == null || !d.existsSync()) return [];
    final reports = d
        .listSync()
        .whereType<File>()
        .where((f) {
          final name = f.uri.pathSegments.last;
          return name.startsWith('crash-') && name.endsWith('.txt');
        })
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path)); // names carry the time
    return reports;
  }

  /// The newest crash report if it is one the user hasn't been told about yet (marks it as told).
  static Future<File?> takeNewCrash() async {
    final reports = crashReports();
    if (reports.isEmpty) return null;
    final newest = reports.first.uri.pathSegments.last;
    final p = await SharedPreferences.getInstance();
    if (p.getString(_seenKey) == newest) return null;
    await p.setString(_seenKey, newest);
    return reports.first;
  }

  /// The last [lines] of dart.log (to copy on a phone, where there's no folder to open).
  static String tail({int lines = 200}) {
    try {
      final all = _file?.readAsLinesSync() ?? const <String>[];
      return all.skip(all.length > lines ? all.length - lines : 0).join('\n');
    } catch (_) {
      return '';
    }
  }
}
