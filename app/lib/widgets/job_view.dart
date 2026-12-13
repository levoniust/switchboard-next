import 'dart:async';

import 'package:flutter/material.dart';

import '../core/board.dart';
import '../core/hub.dart';
import '../main.dart';
import '../skins/skins.dart';

/// The Orchestrator's simple screen (2.2.0): one card that says how far, what now, what is left and
/// what is new; questions above it, problems and the end report below it. Steps, helpers, all news and the work chat
/// are one tap away under "Show details".
class JobView extends StatefulWidget {
  final Session chat;
  final Board? board;
  final Skin skin;
  final VoidCallback onAsk; // focus the input line
  final VoidCallback onWorkChat;
  const JobView({super.key, required this.chat, required this.board, required this.skin, required this.onAsk, required this.onWorkChat});
  @override
  State<JobView> createState() => _JobViewState();
}

class _JobViewState extends State<JobView> {
  bool _details = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    // "2 min ago" and the rough time left change without an event
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
      _load();
    });
  }

  void _load() => widget.chat.node?.loadBoard(widget.chat.pane).ignore();

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin, b = widget.board, chat = widget.chat;
    final busy = chat.status == 'working';
    return Container(
      color: skin.bg,
      child: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (b == null)
                    _box(skin, skin.dim, [
                      Text(busy ? 'Reading your request' : 'Ready for a job',
                          style: TextStyle(color: skin.fg, fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text(
                          busy
                              ? 'The progress shows here as soon as there is a plan.'
                              : 'Write below what you want done. You will see here how far it is, what is left and when it needs you.',
                          style: TextStyle(color: skin.fg, fontSize: 15)),
                    ])
                  else ...[
                    for (final q in b.openQuestions) JobQuestion(key: ValueKey(q.id), chat: chat, q: q, skin: skin),
                    if (b.closed && busy) _note(skin, 'Working on your new message. This is the last job:'),
                    JobCard(board: b, skin: skin),
                    if (b.problem && b.trouble.isNotEmpty)
                      _box(skin, skin.danger, [
                        _title(skin, 'Something went wrong', skin.danger),
                        Text(b.trouble, style: TextStyle(color: skin.fg, fontSize: 15)),
                        const SizedBox(height: 10),
                        Align(alignment: Alignment.centerLeft, child: _button(skin, 'Stop the job', _stop)),
                      ]),
                    if (b.closed && (b.done + b.notDone + b.needs).isNotEmpty) _report(skin, b),
                  ],
                  if (!busy && !RegExp(r'^(finished\.?)?$', caseSensitive: false).hasMatch(chat.last.trim()) && (b == null || b.openQuestions.isEmpty)) _reply(skin, chat.last.trim()),
                  const SizedBox(height: 4),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _button(skin, _details ? 'Hide details' : 'Show details', () => setState(() => _details = !_details)),
                    _button(skin, 'Ask a question', widget.onAsk),
                  ]),
                  if (_details) _detailsArea(skin, b),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(Skin skin, String t) =>
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: TextStyle(color: skin.dim, fontSize: 14)));

  Widget _report(Skin skin, Board b) => _box(skin, skin.ok, [
        for (final (k, v) in [('Done', b.done), ('Not done', b.notDone.isEmpty ? 'Nothing left out' : b.notDone), ('Needs you', b.needs.isEmpty ? 'Nothing' : b.needs)])
          if (v.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '$k: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(text: v),
              ]), style: TextStyle(color: skin.fg, fontSize: 15)),
            ),
      ]);

  Widget _reply(Skin skin, String text) => _box(skin, skin.dim, [
        Text('Latest reply', style: TextStyle(color: skin.dim, fontSize: 13)),
        const SizedBox(height: 4),
        Text(text.replaceAll('**', ''), maxLines: _details ? null : 8, overflow: _details ? null : TextOverflow.ellipsis,
            style: TextStyle(color: skin.fg, fontSize: 15)),
      ]);

  Widget _detailsArea(Skin skin, Board? b) {
    final helpers = [...?b?.helpers.reversed];
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (b != null && b.steps.isNotEmpty) ...[
          _head(skin, 'Steps'),
          for (final s in b.steps) JobStep(step: s, skin: skin),
        ],
        if (helpers.isNotEmpty) ...[
          _head(skin, 'Helpers'),
          for (final h in helpers) _helper(skin, h),
        ],
        if (b != null && b.updates.isNotEmpty) ...[
          _head(skin, 'All news'),
          for (final u in b.updates.reversed.take(40))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '${agoText(u.time)}  ', style: TextStyle(color: skin.dim, fontSize: 13)),
                TextSpan(text: u.text),
              ]), style: TextStyle(color: skin.fg, fontSize: 14)),
            ),
        ],
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerLeft, child: _button(skin, 'Open the work chat', widget.onWorkChat)),
      ]),
    );
  }

  Widget _helper(Skin skin, BoardHelper h) {
    Session? s;
    if (h.state != 'stopped') {
      for (final n in hub.nodes) {
        if (n.name == h.host) s = n.sessionById(h.chat);
      }
    }
    final color = switch (h.state) { 'trouble' => skin.danger, 'waiting' => skin.accent2, 'working' => skin.accent, _ => skin.dim };
    return InkWell(
      onTap: s == null ? null : () => openTerminal(s!),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(children: [
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: h.name),
              TextSpan(text: '  ${h.host}, ', style: TextStyle(color: skin.dim)),
              TextSpan(text: h.stateText, style: TextStyle(color: color)),
            ]), style: TextStyle(color: skin.fg, fontSize: 14)),
          ),
          if (s != null) Icon(Icons.chevron_right, color: skin.dim, semanticLabel: 'Open this helper'),
        ]),
      ),
    );
  }

  Future<void> _stop() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop the job?'),
        content: const Text('The Orchestrator stops its helpers and tells you what is done and what is not.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep going')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Stop the job')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      final n = widget.chat.node!;
      if (widget.chat.status == 'working') {
        // the harness asks for Esc twice to interrupt
        await n.sendKeys(widget.chat, keys: const ['Escape']);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await n.sendKeys(widget.chat, keys: const ['Escape']);
        await Future<void>.delayed(const Duration(milliseconds: 900));
      }
      await n.say(widget.chat, 'Stop this job now. Stop your helpers, undo nothing, then run goblin-agent finish with what is done and what is not.');
      toast('Asked the Orchestrator to stop');
    } catch (e) {
      toast('Not sent: $e');
    }
  }
}

Widget _head(Skin skin, String t) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(skin.head(t), style: TextStyle(color: skin.accent, fontSize: 15, fontWeight: FontWeight.w700)));

Widget _title(Skin skin, String t, Color c) => Padding(
    padding: const EdgeInsets.only(bottom: 6), child: Text(t, style: TextStyle(color: c, fontSize: 16, fontWeight: FontWeight.w700)));

Widget _button(Skin skin, String t, VoidCallback? f) => OutlinedButton(
    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: skin.fg, side: BorderSide(color: skin.accent)),
    onPressed: f,
    child: Text(t));

Widget _box(Skin skin, Color border, List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: skin.surface,
          border: Border.all(color: border == skin.dim ? skin.dim.withValues(alpha: 0.45) : border, width: border == skin.dim ? 1 : 2),
          borderRadius: BorderRadius.circular(skin.radius.clamp(0, 16))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

class JobCard extends StatelessWidget {
  final Board board;
  final Skin skin;
  const JobCard({super.key, required this.board, required this.skin});

  @override
  Widget build(BuildContext context) {
    final b = board, color = b.problem ? skin.danger : skin.accent;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 66, child: Text(k, style: TextStyle(color: skin.dim, fontSize: 15))),
            Expanded(child: Text(v, style: TextStyle(color: skin.fg, fontSize: 15))),
          ]),
        );
    return _box(skin, skin.dim, [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child: Text(b.goal.isEmpty ? 'Your job' : b.goal, style: TextStyle(color: skin.fg, fontSize: 17, fontWeight: FontWeight.w600))),
        const SizedBox(width: 10),
        Text(b.stateText,
            style: TextStyle(
                color: b.problem ? skin.danger : (b.state == 'needs_you' ? skin.accent2 : skin.dim), fontSize: 14, fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 4),
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text('${b.percent}%', style: TextStyle(color: color, fontSize: 44, height: 1.15, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        Text('done', style: TextStyle(color: skin.dim, fontSize: 15)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
            value: b.percent / 100, minHeight: 10, color: color, backgroundColor: skin.dim.withValues(alpha: 0.28), semanticsLabel: 'Progress'),
      ),
      const SizedBox(height: 4),
      row('Now', b.now),
      if (!b.closed || b.left.isNotEmpty) row('Left', b.leftText),
      row('Time', b.timeText),
      if (b.latest.isNotEmpty && !b.closed) row('Latest', '${agoText(b.latestTime)}: ${b.latest}'),
    ]);
  }
}

class JobStep extends StatelessWidget {
  final BoardStep step;
  final Skin skin;
  const JobStep({super.key, required this.step, required this.skin});

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (step.state) {
      'done' => (Icons.check, skin.ok, 'done'),
      'working' => (Icons.play_arrow, skin.accent, 'working on it'),
      'failed' => (Icons.priority_high, skin.danger, 'failed'),
      'skipped' => (Icons.remove, skin.dim, 'skipped'),
      _ => (Icons.radio_button_unchecked, skin.dim, 'to do'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: color, semanticLabel: label),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(step.title,
                style: TextStyle(
                    color: step.state == 'failed' ? skin.danger : (step.state == 'todo' || step.state == 'skipped' ? skin.dim : skin.fg),
                    fontSize: 15,
                    fontWeight: step.state == 'working' ? FontWeight.w700 : FontWeight.w400)),
            if (step.detail.isNotEmpty) Text(step.detail, style: TextStyle(color: skin.dim, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }
}

/// A question with big answer buttons and an optional note (or a note alone as the answer).
class JobQuestion extends StatefulWidget {
  final Session chat;
  final BoardQuestion q;
  final Skin skin;
  const JobQuestion({super.key, required this.chat, required this.q, required this.skin});
  @override
  State<JobQuestion> createState() => _JobQuestionState();
}

class _JobQuestionState extends State<JobQuestion> {
  final _note = TextEditingController();
  late bool _noteOpen = widget.q.options.isEmpty;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _answer(String option) async {
    setState(() => _busy = true);
    try {
      await widget.chat.node!.answerBoard(widget.chat.pane, widget.q.id, option: option, note: _note.text.trim());
      toast(option.isEmpty ? 'Answer sent' : 'Answered: $option');
    } catch (e) {
      toast('Not sent: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin, q = widget.q;
    return _box(skin, skin.accent2, [
      _title(skin, 'I need your answer', skin.accent2),
      Text(q.text, style: TextStyle(color: skin.fg, fontSize: 16)),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final o in q.options)
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _answer(o), child: Text(o)),
        if (!_noteOpen) _button(skin, 'Add a note', () => setState(() => _noteOpen = true)),
      ]),
      if (_noteOpen) ...[
        const SizedBox(height: 10),
        TextField(
          controller: _note,
          minLines: 1,
          maxLines: 4,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: skin.fg, fontSize: 15),
          decoration: InputDecoration(
              isDense: true,
              hintText: q.options.isEmpty ? 'Your answer' : 'Note, sent with the answer you tap',
              hintStyle: TextStyle(color: skin.dim),
              border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        Align(
            alignment: Alignment.centerLeft,
            child: _button(skin, q.options.isEmpty ? 'Send answer' : 'Send only the note',
                _busy || _note.text.trim().isEmpty ? null : () => _answer(''))),
      ],
    ]);
  }
}
