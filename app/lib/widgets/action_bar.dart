import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/hub.dart';
import '../main.dart';
import '../skins/skins.dart';

/// Answers a chat's open question or permission prompt.
///
/// Goblin 0.6.0+ (feature `questions`): EVERY question of the dialog with EVERY choice as a big button, a box for a
/// typed answer where the dialog takes one, and one Send for all of them (the host presses the keys the dialog needs).
/// One single-choice question answers on the tap. Before (2.0.8), only the first question showed, a permission prompt
/// often showed a guessed Yes / No, and answering question 1 left the chat waiting on question 2.
///
/// Older Goblin: the old buttons (one key press).
class ActionBar extends StatefulWidget {
  final Alert alert;
  final Skin skin;

  /// In the chat list: a short preview; dialogs with several questions open the chat ([onOpen]).
  final bool compact;
  final VoidCallback? onOpen;
  const ActionBar({super.key, required this.alert, required this.skin, this.compact = false, this.onOpen});
  @override
  State<ActionBar> createState() => _ActionBarState();
}

class _ActionBarState extends State<ActionBar> {
  Alert? _full; // the alert as GET /api/alerts/{id} gives it: questions read off the screen too
  List<QAnswer> _ans = [];
  final List<TextEditingController> _texts = [];
  bool _busy = false, _loaded = false;

  NodeLink? get _node => widget.alert.node ?? hub.node(null);
  bool get _newHost => _node?.has('questions') ?? false;
  Alert get _a => _full ?? widget.alert;
  List<AskQuestion> get _qs => _a.questions;

  @override
  void initState() {
    super.initState();
    _reset();
    _load();
  }

  @override
  void didUpdateWidget(ActionBar old) {
    super.didUpdateWidget(old);
    if (old.alert.id != widget.alert.id) {
      _full = null;
      _loaded = false;
      _reset();
      _load();
    }
  }

  @override
  void dispose() {
    for (final c in _texts) {
      c.dispose();
    }
    super.dispose();
  }

  void _reset() {
    for (final c in _texts) {
      c.dispose();
    }
    _texts
      ..clear()
      ..addAll([for (final _ in _qs) TextEditingController()]);
    _ans = [for (final _ in _qs) QAnswer()];
  }

  /// The full alert: the host reads a permission prompt's real choices (or a Pi dialog) off the screen on request;
  /// right after the alert the dialog may still be drawing, so try a few times.
  Future<void> _load() async {
    final id = widget.alert.id;
    try {
      for (var i = 0; i < 3 && mounted; i++) {
        final a = await _node!.alert(id);
        if (!mounted || widget.alert.id != id) return;
        final enough = a.questions.isNotEmpty || a.screenOptions.length >= 2;
        if (enough || i == 2) {
          final sameQs = a.questions.length == _qs.length;
          setState(() {
            _full = a;
            _loaded = true;
            if (!sameQs || _ans.length != a.questions.length) _reset();
          });
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    } catch (_) {}
    if (mounted) setState(() => _loaded = true);
  }

  // ---- answering

  bool get _instant => _qs.length == 1 && !_qs.first.multi; // a tap answers

  Future<void> _send() async {
    if (_busy || _ans.any((a) => !a.given)) return;
    setState(() => _busy = true);
    if (settings.haptics) HapticFeedback.lightImpact();
    try {
      final label = await hub.answerAll(_a, _ans);
      toast('Answered: $label');
    } catch (e) {
      toast('$e');
      _load();
    }
    if (mounted) setState(() => _busy = false);
  }

  void _pick(int qi, int option) {
    final q = _qs[qi], a = _ans[qi];
    setState(() {
      if (q.multi) {
        a.pick.contains(option) ? a.pick.remove(option) : a.pick.add(option);
      } else {
        a.pick
          ..clear()
          ..add(option);
        a.text = '';
        _texts[qi].clear();
      }
    });
    if (_instant) _send();
  }

  void _typed(int qi, String t) {
    setState(() {
      _ans[qi].text = t;
      if (!_qs[qi].multi && t.trim().isNotEmpty) _ans[qi].pick.clear();
    });
  }

  Future<void> _legacy(AlertOption o) async {
    setState(() => _busy = true);
    if (settings.haptics) HapticFeedback.lightImpact();
    try {
      final label = await hub.answer(widget.alert, o.key);
      toast('Answered: $label');
    } catch (e) {
      toast('$e');
      _load();
    }
    if (mounted) setState(() => _busy = false);
  }

  // ---- views

  @override
  Widget build(BuildContext context) {
    if (_newHost && _qs.isNotEmpty) return widget.compact ? _compactQuestions() : _questions();
    if (_newHost && _loaded) return _nothingRead();
    return _legacyBar();
  }

  Widget _head({String? trailing}) {
    final skin = widget.skin;
    final icon = _a.type == 'question' ? Icons.help_outline : Icons.shield_outlined;
    return Row(children: [
      Icon(icon, size: 20, color: skin.accent2),
      const SizedBox(width: 8),
      Expanded(
        child: Text(_a.title,
            style: TextStyle(color: skin.fg, fontWeight: FontWeight.w700, fontSize: 15),
            maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
      if (trailing != null) Text(trailing, style: TextStyle(color: skin.dim, fontSize: 12)),
    ]);
  }

  /// The chat screen: every question, readable, every choice a button.
  Widget _questions() {
    final skin = widget.skin;
    final done = _ans.where((a) => a.given).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head(trailing: _qs.length > 1 ? '$done of ${_qs.length} answered' : null),
      // a permission prompt: what it wants to do (the command, the file)
      if (_a.type == 'permission' && _a.body.isNotEmpty && _a.body != _qs.first.question)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(_a.body,
              style: TextStyle(color: skin.fg.withValues(alpha: 0.85), fontSize: 12, fontFamily: 'JetBrainsMono')),
        ),
      for (var i = 0; i < _qs.length; i++) _question(i),
      if (!_instant || _qs.first.other) ...[
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _busy || _ans.any((a) => !a.given) ? null : _send,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send),
          label: Text(_qs.length > 1 ? 'Send all ${_qs.length} answers' : 'Send answer'),
          style: FilledButton.styleFrom(
            backgroundColor: skin.accent,
            foregroundColor: skin.brightness == Brightness.dark ? Colors.black : Colors.white,
            minimumSize: const Size.fromHeight(46),
          ),
        ),
      ],
    ]);
  }

  Widget _question(int qi) {
    final skin = widget.skin;
    final q = _qs[qi];
    final a = _ans[qi];
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: skin.bg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(skin.radius.clamp(4, 12)),
        border: Border.all(color: (a.given ? skin.accent : skin.dim).withValues(alpha: 0.4)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (_qs.length > 1)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text('${qi + 1}.', style: TextStyle(color: skin.accent, fontWeight: FontWeight.w700)),
            ),
          if (q.header.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                  color: skin.accent2.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(6)),
              child: Text(q.header.toUpperCase(),
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1, color: skin.accent2)),
            ),
          const Spacer(),
          if (q.multi) Text('pick any', style: TextStyle(color: skin.dim, fontSize: 11)),
          if (a.given) Icon(Icons.check_circle, size: 16, color: skin.accent),
        ]),
        if (q.question.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: SelectableText(q.question, style: TextStyle(color: skin.fg, fontSize: 15, height: 1.3)),
          ),
        for (var j = 0; j < q.options.length; j++)
          _OptionButton(
            skin: skin,
            option: q.options[j],
            multi: q.multi,
            selected: a.pick.contains(j + 1),
            enabled: !_busy,
            onTap: () => _pick(qi, j + 1),
          ),
        if (q.other)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextField(
              controller: _texts[qi],
              enabled: !_busy,
              minLines: 1,
              maxLines: 4,
              textInputAction: _instant ? TextInputAction.send : TextInputAction.done,
              onChanged: (t) => _typed(qi, t),
              onSubmitted: (_) => _instant ? _send() : null,
              style: TextStyle(color: skin.fg, fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                hintText: q.options.isEmpty ? 'Type your answer' : (q.multi ? 'Add your own (optional)' : 'Or type your own answer'),
                hintStyle: TextStyle(color: skin.dim, fontSize: 13),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
      ]),
    );
  }

  /// The chat list: one single-choice question answers right here; anything bigger opens the chat.
  Widget _compactQuestions() {
    final skin = widget.skin;
    if (_instant && _qs.first.options.isNotEmpty) {
      final q = _qs.first;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(),
        if (q.question.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text(q.question, maxLines: 3, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: skin.fg.withValues(alpha: 0.85), fontSize: 13)),
          ),
        for (var j = 0; j < q.options.length; j++)
          _OptionButton(
              skin: skin, option: q.options[j], multi: false, selected: false, enabled: !_busy, dense: true,
              onTap: () => _pick(0, j + 1)),
        if (q.other)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                onPressed: widget.onOpen, icon: const Icon(Icons.keyboard, size: 16), label: const Text('Type an answer…')),
          ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head(),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 6),
        child: Text(_qs.map((q) => '• ${q.question}').join('\n'), maxLines: 4, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: skin.fg.withValues(alpha: 0.85), fontSize: 13)),
      ),
      FilledButton.icon(
        onPressed: widget.onOpen,
        icon: const Icon(Icons.question_answer_outlined),
        label: Text(_qs.length > 1 ? 'Answer ${_qs.length} questions' : 'Answer'),
        style: FilledButton.styleFrom(
          backgroundColor: skin.accent,
          foregroundColor: skin.brightness == Brightness.dark ? Colors.black : Colors.white,
        ),
      ),
    ]);
  }

  /// A Goblin that knows questions but could not read this prompt's choices: say so instead of guessing Yes / No.
  Widget _nothingRead() {
    final skin = widget.skin;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head(),
      if (_a.body.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_a.body, maxLines: widget.compact ? 3 : 8, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: skin.fg.withValues(alpha: 0.85), fontSize: 13)),
        ),
      const SizedBox(height: 6),
      if (widget.compact)
        Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(onPressed: widget.onOpen, child: const Text('Open the chat to answer')))
      else
        Text('Choose in the chat below.', style: TextStyle(color: skin.dim, fontSize: 12)),
    ]);
  }

  // ---- Goblin before 0.6.0

  List<AlertOption> get _legacyOptions {
    final a = widget.alert;
    if (a.type == 'question' && a.options.isNotEmpty) return a.options;
    final s = _full?.screenOptions;
    if (s != null && s.length >= 2) return s;
    if (a.options.isNotEmpty) return a.options;
    return [AlertOption('1', 'Yes'), AlertOption('no', 'No')];
  }

  Widget _legacyBar() {
    final skin = widget.skin;
    final a = widget.alert;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head(),
      if (a.body.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: Text(a.body,
              maxLines: widget.compact ? 2 : 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: skin.fg.withValues(alpha: 0.8), fontSize: 12, fontFamily: 'JetBrainsMono')),
        ),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 6, children: [
        for (final o in _legacyOptions)
          _isNo(o)
              ? OutlinedButton(onPressed: _busy ? null : () => _legacy(o), child: Text(_short(o.label)))
              : FilledButton(
                  onPressed: _busy ? null : () => _legacy(o),
                  style: FilledButton.styleFrom(
                    backgroundColor: o.key == '1' ? skin.accent : skin.accent2,
                    foregroundColor: skin.brightness == Brightness.dark ? Colors.black : Colors.white,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_short(o.label)),
                ),
      ]),
    ]);
  }

  bool _isNo(AlertOption o) => o.label.toLowerCase().startsWith('no') || o.label.toLowerCase().startsWith('chat about');

  String _short(String l) {
    final t = l.replaceAll(RegExp(r'\s+·.*$'), '');
    return t.length > 42 ? '${t.substring(0, 40)}…' : t;
  }
}

/// One choice: full width, the whole label (it wraps), its description under it, a check or radio mark.
class _OptionButton extends StatelessWidget {
  final Skin skin;
  final AlertOption option;
  final bool multi, selected, enabled, dense;
  final VoidCallback onTap;
  const _OptionButton(
      {required this.skin,
      required this.option,
      required this.multi,
      required this.selected,
      required this.enabled,
      required this.onTap,
      this.dense = false});

  @override
  Widget build(BuildContext context) {
    final mark = multi
        ? (selected ? Icons.check_box : Icons.check_box_outline_blank)
        : (selected ? Icons.radio_button_checked : Icons.radio_button_unchecked);
    final no = option.label.toLowerCase().startsWith('no');
    final color = selected ? skin.accent : (no ? skin.danger : skin.fg);
    return Padding(
      padding: EdgeInsets.only(top: dense ? 4 : 6),
      child: Material(
        color: selected ? skin.accent.withValues(alpha: 0.16) : skin.surface,
        borderRadius: BorderRadius.circular(skin.radius.clamp(4, 12)),
        child: InkWell(
          borderRadius: BorderRadius.circular(skin.radius.clamp(4, 12)),
          onTap: enabled ? onTap : null,
          child: Container(
            constraints: BoxConstraints(minHeight: dense ? 38 : 46),
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: dense ? 6 : 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(skin.radius.clamp(4, 12)),
              border: Border.all(color: (selected ? skin.accent : skin.dim).withValues(alpha: selected ? 0.9 : 0.35)),
            ),
            child: Row(children: [
              Icon(mark, size: 20, color: selected ? skin.accent : skin.dim),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(option.label,
                      style: TextStyle(color: color, fontSize: dense ? 14 : 15, fontWeight: FontWeight.w600)),
                  if (option.detail.isNotEmpty && option.detail != option.label)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(option.detail,
                          maxLines: dense ? 2 : 6,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: skin.dim, fontSize: 12.5, height: 1.25)),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
