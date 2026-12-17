/// The model ranking (feature `ranking`): what the test service on one computer measured.
class RankTask {
  final String task;
  final int passed, tries;
  final double minutes;
  RankTask.fromJson(Map<String, dynamic> j)
      : task = j['task'] as String? ?? '',
        passed = (j['passed'] as num?)?.toInt() ?? 0,
        tries = (j['tries'] as num?)?.toInt() ?? 0,
        minutes = (j['minutes'] as num?)?.toDouble() ?? 0;

  String get text => '$passed of $tries · ${minutes < 10 ? minutes.toStringAsFixed(1) : minutes.round()} min';
}

class RankedModel {
  final String id, model, program, pc, setup, kind; // kind: '' | old | comparison
  final int rating, low, high, passed, tries, tokensPerSecond;
  final DateTime? tested;
  final List<RankTask> tasks;
  RankedModel.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        model = j['model'] as String? ?? '?',
        program = j['program'] as String? ?? '',
        pc = j['pc'] as String? ?? '',
        setup = j['setup'] as String? ?? '',
        kind = j['kind'] as String? ?? '',
        rating = (j['rating'] as num?)?.toInt() ?? 0,
        low = (j['low'] as num?)?.toInt() ?? 0,
        high = (j['high'] as num?)?.toInt() ?? 0,
        passed = (j['passed'] as num?)?.toInt() ?? 0,
        tries = (j['tries'] as num?)?.toInt() ?? 0,
        tokensPerSecond = (j['tokens_per_second'] as num?)?.toInt() ?? 0,
        tested = j['tested'] is num ? DateTime.fromMillisecondsSinceEpoch((j['tested'] as num).toInt()) : null,
        tasks = [for (final t in (j['tasks'] as List?) ?? const []) RankTask.fromJson((t as Map).cast<String, dynamic>())];

  bool get old => kind == 'old';
  String get where => [pc, program].where((s) => s.isNotEmpty).join(' · ');
}

class Ranking {
  final DateTime updated;
  final bool preliminary;
  final List<RankedModel> models; // best first
  Ranking.fromJson(Map<String, dynamic> j)
      : updated = DateTime.fromMillisecondsSinceEpoch((j['updated'] as num?)?.toInt() ?? 0),
        preliminary = j['preliminary'] == true,
        models = [for (final m in (j['models'] as List?) ?? const []) RankedModel.fromJson((m as Map).cast<String, dynamic>())]
          ..sort((a, b) => b.rating.compareTo(a.rating));

  List<RankedModel> get current => [for (final m in models) if (!m.old) m];
  List<RankedModel> get earlier => [for (final m in models) if (m.old) m];
}

/// One model in the automatic tests (feature `model_tests`).
class TestItem {
  final String id, model, pc, program, state, note; // state: waiting | testing | done | problem | skipped
  final int done, total;
  TestItem.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        model = j['model'] as String? ?? '?',
        pc = j['pc'] as String? ?? '',
        program = j['program'] as String? ?? '',
        state = j['state'] as String? ?? '',
        note = j['note'] as String? ?? '',
        done = (j['done'] as num?)?.toInt() ?? 0,
        total = (j['total'] as num?)?.toInt() ?? 0;
}

/// What the test service does now. It finds new models, tests them when their computer is free, and gets over problems by itself.
class ModelTests {
  final bool running, paused;
  final String now, problem; // now: "" = nothing is being tested
  final DateTime? since;
  final List<TestItem> items;
  ModelTests.fromJson(Map<String, dynamic> j)
      : running = j['running'] != false,
        paused = j['paused'] == true,
        now = j['now'] is Map ? '${(j['now'] as Map)['model']} on ${(j['now'] as Map)['pc']}: ${(j['now'] as Map)['task']}' : '',
        since = j['now'] is Map && (j['now'] as Map)['started'] is num ? DateTime.fromMillisecondsSinceEpoch(((j['now'] as Map)['started'] as num).toInt()) : null,
        problem = j['bench'] is Map ? (j['bench'] as Map)['problem'] as String? ?? '' : '',
        items = [for (final m in (j['items'] as List?) ?? const []) TestItem.fromJson((m as Map).cast<String, dynamic>())];

  TestItem? of(String id) => items.where((i) => i.id == id).firstOrNull;

  /// What still has to happen, the ones that need a person first.
  List<TestItem> get open => [
        for (final s in const ['problem', 'testing', 'waiting', 'skipped'])
          for (final i in items)
            if (i.state == s) i
      ];

  String get line => !running
      ? 'The test service is not running. It starts again by itself; if this stays, look at the computer it runs on.'
      : problem.isNotEmpty
          ? 'Tests cannot run now: $problem It is tried again by itself.'
          : paused
              ? 'Paused. Nothing is tested until you switch it on again.'
              : now.isNotEmpty
                  ? 'Testing now: $now${since == null ? '' : ' (${DateTime.now().difference(since!).inMinutes} min)'}'
                  : open.any((i) => i.state == 'waiting')
                      ? 'On. Tests start when a computer is free.'
                      : 'On. Every model is tested; a new one is tested by itself.';
}
