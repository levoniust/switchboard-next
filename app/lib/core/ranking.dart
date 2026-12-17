/// The model ranking (feature `ranking`): what a test program on one computer measured. Read only: nothing here starts a test.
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
  final String model, program, pc, setup, kind; // kind: '' | old | comparison
  final int rating, low, high, passed, tries, tokensPerSecond;
  final DateTime? tested;
  final List<RankTask> tasks;
  RankedModel.fromJson(Map<String, dynamic> j)
      : model = j['model'] as String? ?? '?',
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
