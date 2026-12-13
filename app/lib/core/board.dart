/// The orchestrator's job as Goblin keeps it (feature `board2`, Goblin 0.8.0): goal, steps, percent, news, questions,
/// helpers, and a `view` with the few lines a person wants to know. Goblin works the view out; the app only shows it.
DateTime _time(Object? ms) => DateTime.fromMillisecondsSinceEpoch((ms as num?)?.toInt() ?? 0);
List<T> _list<T>(Object? l, T Function(Map<String, dynamic>) f) =>
    [for (final x in (l as List?) ?? const []) f((x as Map).cast<String, dynamic>())];

class BoardStep {
  final String title, state, note; // state: todo | working | done | failed | skipped
  final int part, parts;
  BoardStep.fromJson(Map<String, dynamic> j)
      : title = j['title'] as String? ?? '',
        state = j['state'] as String? ?? 'todo',
        note = j['note'] as String? ?? '',
        part = (j['part'] as num?)?.toInt() ?? 0,
        parts = (j['parts'] as num?)?.toInt() ?? 0;

  /// The small line under the title.
  String get detail => [if (state == 'working' && parts > 0) '$part of $parts finished', if (note.isNotEmpty) note].join('. ');
}

class BoardUpdate {
  final DateTime time;
  final String text;
  BoardUpdate.fromJson(Map<String, dynamic> j)
      : time = _time(j['ts']),
        text = j['text'] as String? ?? '';
}

class BoardQuestion {
  final String id, text, state;
  final List<String> options;
  final DateTime time;
  BoardQuestion.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        text = j['text'] as String? ?? '',
        state = j['state'] as String? ?? 'open',
        options = ((j['options'] as List?) ?? const []).cast<String>(),
        time = _time(j['ts']);
}

/// A worker chat of the job, on any computer.
class BoardHelper {
  final String host, chat, name, state; // state: working | waiting | done | trouble | stopped
  BoardHelper.fromJson(Map<String, dynamic> j)
      : host = j['host'] as String? ?? '',
        chat = j['chat'] as String? ?? '',
        name = j['name'] as String? ?? '',
        state = j['state'] as String? ?? '';
  String get stateText =>
      const {'working': 'working', 'waiting': 'waiting for an answer', 'done': 'finished', 'trouble': 'in trouble', 'stopped': 'closed'}[state] ?? state;
}

class Board {
  final String pane, goal;
  final int percent;
  final bool closed;
  final List<BoardStep> steps;
  final List<BoardUpdate> updates; // oldest first
  final List<BoardQuestion> questions;
  final List<BoardHelper> helpers;
  final String done, notDone, needs; // how the job ended
  // the view
  final String state; // starting | working | needs_you | problem | paused | finished | ended (not all done) | stopped
  final String now, latest;
  final DateTime latestTime;
  final List<String> left;
  final int etaMin, etaMax, minutes;

  Board._(Map<String, dynamic> j, Map<String, dynamic> v, Map<String, dynamic> r)
      : pane = j['pane'] as String? ?? '',
        goal = j['goal'] as String? ?? '',
        percent = ((j['percent'] as num?)?.toInt() ?? 0).clamp(0, 100),
        closed = j['closed'] as bool? ?? false,
        steps = _list(j['steps'], BoardStep.fromJson),
        updates = _list(j['updates'], BoardUpdate.fromJson),
        questions = _list(j['questions'], BoardQuestion.fromJson),
        helpers = _list(j['helpers'], BoardHelper.fromJson),
        done = r['done'] as String? ?? '',
        notDone = r['not_done'] as String? ?? '',
        needs = r['needs'] as String? ?? '',
        state = v['state'] as String? ?? 'working',
        now = v['now'] as String? ?? '',
        latest = v['latest'] as String? ?? '',
        latestTime = _time(v['latest_ts']),
        left = ((v['left'] as List?) ?? const []).cast<String>(),
        etaMin = (v['eta_min'] as num?)?.toInt() ?? 0,
        etaMax = (v['eta_max'] as num?)?.toInt() ?? 0,
        minutes = (v['minutes'] as num?)?.toInt() ?? 0;

  /// null = a board from before Goblin 0.8.0, which has no view.
  static Board? fromJson(Map<String, dynamic> j) {
    final v = j['view'];
    if (v is! Map) return null;
    return Board._(j, v.cast<String, dynamic>(), ((j['result'] as Map?) ?? const {}).cast<String, dynamic>());
  }

  List<BoardQuestion> get openQuestions => closed ? const [] : [for (final q in questions) if (q.state == 'open') q];
  bool get problem => state == 'problem';

  String get stateText =>
      const {
        'starting': 'Getting ready',
        'working': 'Working',
        'needs_you': 'Needs you',
        'problem': 'Problem',
        'paused': 'Paused',
        'finished': 'Finished',
        'ended': 'Ended, not all done',
        'stopped': 'Stopped',
      }[state] ??
      'Working';

  String get leftText {
    if (left.isEmpty) return closed || state == 'needs_you' ? 'Nothing else' : (steps.isEmpty ? 'Not known yet' : 'Only this step');
    if (left.length == 1) return left[0];
    if (left.length == 2) return '${left[0]}, then ${_lower(left[1])}';
    return '${left[0]}, ${_lower(left[1])} and ${left.length - 2} more ${left.length == 3 ? 'step' : 'steps'}';
  }

  String get timeText => switch (state) {
        'finished' || 'ended' => 'It took ${minutesText(minutes)}',
        'needs_you' => 'Goes on when you answer',
        'paused' || 'stopped' => 'Nothing is running right now',
        _ => etaMax > 0 ? 'About $etaMin to $etaMax minutes left' : 'Too early to say',
      };

  /// What went wrong, in one line ('' = nothing).
  String get trouble {
    for (final h in helpers) {
      if (h.state == 'trouble') return 'A helper on ${h.host} is in trouble: ${h.name}';
    }
    for (final s in steps.reversed) {
      if (s.state == 'failed') return s.note.isEmpty ? '"${s.title}" failed.' : '"${s.title}" failed. ${s.note}';
    }
    return '';
  }
}

String _lower(String s) => s.length > 1 && s[1].toUpperCase() != s[1] ? s[0].toLowerCase() + s.substring(1) : s;

String minutesText(int m) => m < 1
    ? 'less than a minute'
    : m < 60
        ? (m == 1 ? '1 minute' : '$m minutes')
        : '${m ~/ 60} h ${m % 60} min';

/// "just now", "2 min ago", "3 h ago", "Dec 2".
String agoText(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inSeconds < 45) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes.clamp(1, 59)} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[t.month - 1]} ${t.day}';
}
