import 'package:flutter/material.dart';

import '../core/hub.dart';
import '../main.dart';
import '../skins/chrome.dart';

/// The pinned "Goblin" chat (Tim 2026-11-17): one chat that plans the work and hands it to the local models on the
/// Goblin computers. Shows the orchestrator's state and its workers; tap to open it (it starts on first use).
class GoblinCard extends StatefulWidget {
  const GoblinCard({super.key});

  @override
  State<GoblinCard> createState() => _GoblinCardState();
}

class _GoblinCardState extends State<GoblinCard> {
  bool _starting = false;

  Future<void> _open() async {
    final s = hub.orchestratorChat;
    if (s != null) return openTerminal(s);
    setState(() => _starting = true);
    try {
      final n = await hub.startOrchestrator();
      if (n != null) {
        openTerminal(n);
      } else {
        toast('The orchestrator did not start');
      }
    } catch (e) {
      toast('Could not start the orchestrator: $e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  // listens itself: it sits in the list as a const widget, which its parent never rebuilds
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: hub, builder: (context, _) => _card());

  Widget _card() {
    final skin = settings.skin;
    final o = hub.orchestrator;
    if (o == null) return const SizedBox.shrink();
    final chat = hub.orchestratorChat;
    final workers = chat == null ? const <Session>[] : hub.workersOf(chat);
    final status = _starting ? 'starting…' : chat == null ? 'not running · tap to start' : statusLabel(chat.status);
    final busy = workers.where((w) => w.status == 'working').length;
    return SkinPanel(
      skin: skin,
      tint: chat == null ? skin.dim : statusColor(skin, chat.status),
      onTap: _starting ? null : _open,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.hub_outlined, color: skin.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(skin.head('Goblin'), style: TextStyle(color: skin.fg, fontWeight: FontWeight.bold, fontSize: 16)),
              Text('$status · plans on ${o.$1.name}${o.$2.model != null ? ' (${o.$2.model})' : ''}',
                  style: TextStyle(color: skin.dim, fontSize: 12)),
            ]),
          ),
          if (workers.isNotEmpty)
            Text('$busy/${workers.length} working', style: TextStyle(color: skin.dim, fontSize: 12)),
        ]),
        if (chat != null && chat.last.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(chat.last, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: skin.fg, fontSize: 13)),
        ],
        for (final w in workers)
          InkWell(
            onTap: () => openTerminal(w),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Icon(Icons.subdirectory_arrow_right, size: 16, color: skin.dim),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('${w.name} · ${w.node?.name ?? ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: skin.fg, fontSize: 13)),
                ),
                Text(statusLabel(w.status), style: TextStyle(color: statusColor(skin, w.status), fontSize: 12)),
              ]),
            ),
          ),
      ]),
    );
  }
}
