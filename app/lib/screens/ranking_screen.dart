import 'dart:async';

import 'package:flutter/material.dart';

import '../core/ranking.dart';
import '../main.dart';
import '../skins/chrome.dart';
import '../skins/skins.dart';

/// Settings → Model ranking: which model does best on the same test jobs, on which computer. Best first.
class RankingScreen extends StatefulWidget {
  final Future<Ranking> Function()? load; // defaults to the network; tests pass their own
  final Future<ModelTests?> Function()? tests;
  final Future<void> Function({bool? paused, String? again})? press;
  final Skin? skin;
  const RankingScreen({super.key, this.load, this.tests, this.press, this.skin});

  @override
  State<RankingScreen> createState() => _RankingScreenState();
}

class _RankingScreenState extends State<RankingScreen> {
  Ranking? _r;
  String? _error;
  bool _busy = false;
  ModelTests? _t;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _look());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// What the tests do, again and again while the page is open; a finished job also brings new ratings.
  Future<void> _look() async {
    try {
      final t = await (widget.tests ?? hub.modelTests)();
      if (!mounted) return;
      int done(ModelTests? x) => x?.items.fold<int>(0, (s, i) => s + i.done) ?? 0;
      final more = _t != null && done(t) != done(_t);
      setState(() => _t = t);
      if (more && !_busy) await _load();
    } catch (_) {
      // keeps what it showed; the ranking's own message says when the computer is away
    }
  }

  Future<void> _press({bool? paused, String? again}) async {
    final bar = ScaffoldMessenger.of(context);
    try {
      await (widget.press ?? hub.pressTests)(paused: paused, again: again);
      if (again != null) bar.showSnackBar(const SnackBar(content: Text('It is tested again when its computer is free.')));
    } catch (e) {
      bar.showSnackBar(SnackBar(content: Text('$e')));
    }
    await _look();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    unawaited(_look());
    try {
      final r = await (widget.load ?? hub.ranking)();
      if (mounted) {
        setState(() {
          _r = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin ?? settings.skin, r = _r;
    final dim = TextStyle(color: skin.dim, fontSize: 13);
    return Theme(
      data: skin.theme,
      child: Scaffold(
        body: SkinBackground(
          skin: skin,
          child: Column(children: [
            SkinHeader(
              skin: skin,
              title: 'Model ranking',
              leading: IconButton(tooltip: 'Back', icon: Icon(Icons.arrow_back, color: skin.fg), onPressed: () => Navigator.of(context).pop()),
              actions: [IconButton(tooltip: 'Load again', icon: Icon(Icons.refresh, color: skin.fg), onPressed: _busy ? null : _load)],
            ),
            Expanded(
              child: r == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: _error == null ? const CircularProgressIndicator() : Text(_error!, textAlign: TextAlign.center, style: dim),
                      ),
                    )
                  : ListView(padding: EdgeInsets.fromLTRB(12, 4, 12, 24 + MediaQuery.paddingOf(context).bottom), children: [
                      if (_error != null)
                        Padding(padding: const EdgeInsets.all(8), child: Text('Could not load again: $_error', style: TextStyle(color: skin.danger, fontSize: 13))),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                        child: Text(
                          'Every model gets the same test jobs. A higher rating is better. The bar shows the likely range: where bars overlap, '
                          'the order is not certain.${r.preliminary ? '\nEarly numbers: few jobs and few tries so far. Goblin does not pick agents by them.' : ''}',
                          style: dim,
                        ),
                      ),
                      if (_t != null) _TestsCard(t: _t!, skin: skin, press: _press),
                      for (final (i, m) in r.current.indexed)
                        _ModelCard(key: ValueKey(m.id), m: m, place: i + 1, all: r, skin: skin, again: _t?.of(m.id)?.state == 'done' ? () => _press(again: m.id) : null),
                      if (r.earlier.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
                          child: Text(skin.head('Earlier setups, no longer used'),
                              style: TextStyle(color: skin.accent, fontWeight: FontWeight.w700, letterSpacing: 1, fontSize: 13)),
                        ),
                      for (final m in r.earlier) _ModelCard(m: m, all: r, skin: skin),
                      Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text('Last change: ${_day(r.updated)}', style: dim)),
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}

String _day(DateTime t) => '${t.year}-${'${t.month}'.padLeft(2, '0')}-${'${t.day}'.padLeft(2, '0')}';

/// The automatic tests: what happens now, what still waits and why, and the buttons.
class _TestsCard extends StatelessWidget {
  final ModelTests t;
  final Skin skin;
  final Future<void> Function({bool? paused, String? again}) press;
  const _TestsCard({required this.t, required this.skin, required this.press});

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(color: skin.dim, fontSize: 13);
    final bad = !t.running || t.problem.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SkinPanel(
        skin: skin,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Automatic tests', style: TextStyle(color: skin.fg, fontWeight: FontWeight.w700, fontSize: 16))),
            Switch(value: !t.paused, onChanged: (on) => press(paused: !on)),
          ]),
          Text(t.line, style: TextStyle(color: bad ? skin.danger : skin.fg, fontSize: 13)),
          for (final i in t.open) ...[
            const SizedBox(height: 10),
            Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
              Text('${i.model} · ${i.pc}', style: TextStyle(color: skin.fg, fontSize: 13)),
              Text(
                switch (i.state) {
                  'problem' => 'could not be tested',
                  'testing' => 'testing, ${i.done} of ${i.total} done',
                  'skipped' => 'left out',
                  _ => '${i.done} of ${i.total} done',
                },
                style: TextStyle(color: i.state == 'problem' ? skin.danger : skin.dim, fontSize: 13),
              ),
            ]),
            if (i.note.isNotEmpty) Text(i.note, style: small),
            if (i.state == 'problem' || i.state == 'skipped')
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => press(again: i.id), child: Text('Test again', style: TextStyle(color: skin.accent))),
              ),
          ],
        ]),
      ),
    );
  }
}

class _ModelCard extends StatefulWidget {
  final RankedModel m;
  final int? place;
  final Ranking all;
  final Skin skin;
  final VoidCallback? again;
  const _ModelCard({super.key, required this.m, this.place, required this.all, required this.skin, this.again});

  @override
  State<_ModelCard> createState() => _ModelCardState();
}

class _ModelCardState extends State<_ModelCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.m, skin = widget.skin;
    final small = TextStyle(color: skin.dim, fontSize: 13);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Semantics(
        button: true,
        expanded: _open,
        child: SkinPanel(
          skin: skin,
          tint: m.old ? skin.dim : null,
          onTap: () => setState(() => _open = !_open),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${widget.place == null ? '' : '${widget.place}. '}${m.model}',
                      style: TextStyle(color: skin.fg, fontWeight: FontWeight.w700, fontSize: 16)),
                  Text(m.kind == 'comparison' ? '${m.where} · only for comparison' : m.where, style: small),
                  if (m.setup.isNotEmpty) Text(m.setup, style: small),
                ]),
              ),
              const SizedBox(width: 12),
              Text('${m.rating}', style: TextStyle(color: m.old ? skin.dim : skin.accent, fontWeight: FontWeight.w700, fontSize: 22)),
              Icon(_open ? Icons.expand_less : Icons.expand_more, color: skin.dim),
            ]),
            const SizedBox(height: 8),
            _RangeBar(m: m, all: widget.all, skin: skin),
            const SizedBox(height: 6),
            Wrap(spacing: 14, runSpacing: 2, children: [
              Text('likely ${m.low} to ${m.high}', style: small),
              Text('passed ${m.passed} of ${m.tries}', style: small),
              if (m.tokensPerSecond > 0) Text('${m.tokensPerSecond} tokens/s', style: small),
              if (m.tested != null) Text('tested ${_day(m.tested!)}', style: small),
            ]),
            if (_open) ...[
              const SizedBox(height: 8),
              for (final t in m.tasks)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Icon(t.passed == 0 ? Icons.close : (t.passed == t.tries ? Icons.check : Icons.remove),
                        size: 18, color: t.passed == 0 ? skin.danger : (t.passed == t.tries ? skin.ok : skin.dim)),
                    const SizedBox(width: 8),
                    Expanded(
                      // the result moves under the job's name when there is no room beside it
                      child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
                        Text(t.task, style: TextStyle(color: skin.fg, fontSize: 13)),
                        Text(t.text, style: small),
                      ]),
                    ),
                  ]),
                ),
              if (widget.again != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: widget.again, child: Text('Test again', style: TextStyle(color: skin.accent))),
                ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// The likely range as a band and the rating as a mark, on one scale for all models.
class _RangeBar extends StatelessWidget {
  final RankedModel m;
  final Ranking all;
  final Skin skin;
  const _RangeBar({required this.m, required this.all, required this.skin});

  @override
  Widget build(BuildContext context) {
    final lo = all.models.map((x) => x.low).reduce((a, b) => a < b ? a : b).toDouble();
    final hi = all.models.map((x) => x.high).reduce((a, b) => a > b ? a : b).toDouble();
    return ExcludeSemantics(
      child: SizedBox(height: 12, width: double.infinity, child: CustomPaint(painter: _RangePainter(m, lo, hi > lo ? hi - lo : 1, m.old ? skin.dim : skin.accent, skin.dim))),
    );
  }
}

class _RangePainter extends CustomPainter {
  final RankedModel m;
  final double lo, span;
  final Color color, line;
  _RangePainter(this.m, this.lo, this.span, this.color, this.line);

  @override
  void paint(Canvas canvas, Size size) {
    double x(num v) => ((v - lo) / span).clamp(0.0, 1.0) * size.width;
    canvas.drawRect(Rect.fromLTWH(0, 5, size.width, 2), Paint()..color = line.withValues(alpha: 0.25));
    canvas.drawRRect(RRect.fromLTRBR(x(m.low), 3, x(m.high), 9, const Radius.circular(3)), Paint()..color = color.withValues(alpha: 0.45));
    canvas.drawRect(Rect.fromLTWH((x(m.rating) - 2).clamp(0.0, size.width - 4), 0, 4, 12), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RangePainter o) => o.m != m || o.lo != lo || o.span != span || o.color != color || o.line != line;
}
