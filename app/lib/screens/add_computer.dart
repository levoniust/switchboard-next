import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/hub.dart';
import '../core/network.dart';
import '../main.dart';
import '../skins/skins.dart';
import 'network_panel.dart';

/// Opens "Add a computer": one line to type on the new computer, then its approval, all in one place.
Future<void> showAddComputer(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: settings.skin.bg,
      builder: (_) => AddComputer(request: hub.addComputer, fleet: hub),
    );

class AddComputer extends StatefulWidget {
  final Future<AddLine> Function() request;
  final Fleet fleet;
  const AddComputer({super.key, required this.request, required this.fleet});

  @override
  State<AddComputer> createState() => _AddComputerState();
}

class _AddComputerState extends State<AddComputer> {
  AddLine? line;
  String? error;
  late Set<String> before = _hosts();

  Set<String> _hosts() => {for (final h in widget.fleet.net.hostList()) h.id};

  @override
  void initState() {
    super.initState();
    before;
    _ask();
  }

  void _another() {
    before = _hosts();
    _ask();
  }

  Future<void> _ask() async {
    setState(() {
      line = null;
      error = null;
    });
    try {
      final l = await widget.request();
      if (mounted) setState(() => line = l);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final skin = settings.skin;
    final dim = TextStyle(color: skin.dim, fontSize: 13);
    return ListenableBuilder(
      listenable: widget.fleet,
      builder: (context, _) {
        final added = widget.fleet.net.hostList().where((h) => !before.contains(h.id)).toList();
        final waiting = widget.fleet.net.pending.any((p) => p.kind == 'host');
        final l = line;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + MediaQuery.viewPaddingOf(context).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text('Add a computer', style: TextStyle(color: skin.fg, fontSize: 20, fontWeight: FontWeight.w700))),
              IconButton(tooltip: 'Close', icon: Icon(Icons.close, color: skin.dim), onPressed: () => Navigator.pop(context)),
            ]),
            for (final h in added)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Icon(Icons.check_circle, color: skin.ok),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${h.name} is in your network.', style: TextStyle(color: skin.fg, fontWeight: FontWeight.w600))),
                ]),
              ),
            if (waiting) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: PendingCard()),
            if (error != null) ...[
              Text(error!, style: TextStyle(color: skin.danger)),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _ask, child: const Text('Try again'))),
            ] else if (added.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(icon: const Icon(Icons.add), label: const Text('Add another'), onPressed: _another),
              )
            else if (l == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              Text('On the new computer, type one line. It installs Goblin and asks to join; you approve it here.', style: dim),
              _block(skin, Icons.laptop_windows, 'Windows', 'Right-click Start, choose Terminal or PowerShell', l.windows),
              _block(skin, Icons.terminal, 'Linux', 'In a terminal, as your normal user', l.linux),
              const SizedBox(height: 12),
              Text('Works for one computer, until ${TimeOfDay.fromDateTime(l.expires).format(context)}.', style: dim),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(icon: const Icon(Icons.refresh), label: const Text('New line'), onPressed: _ask),
              ),
            ],
          ]),
        );
      },
    );
  }

  Widget _block(Skin skin, IconData icon, String title, String how, String text) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: skin.accent),
            const SizedBox(width: 8),
            Text(title, style: TextStyle(color: skin.fg, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 2),
          Text(how, style: TextStyle(color: skin.dim, fontSize: 12)),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: skin.dim.withValues(alpha: .5)), borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(text, style: TextStyle(color: skin.fg, fontFamily: 'JetBrainsMono', fontSize: 15, height: 1.4,
                          // typed by hand: no joined signs for :// and the like
                          fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')])),
                ),
              ),
              IconButton(
                tooltip: 'Copy the $title line',
                icon: Icon(Icons.copy, color: skin.accent),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: text));
                  toast('Copied');
                },
              ),
            ]),
          ),
        ]),
      );
}
