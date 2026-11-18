import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'crash_log.dart';

/// Debug-only diagnosis for the Windows engine crash in AccessibilityBridge::CreateRemoveReparentedNodesUpdate
/// (2026-11-17). After every frame it copies the semantics tree and checks it the way the engine's bridge does:
/// - MOVE: a node got a new parent (the engine handles this with a two-step update; the crashing code path)
/// - ROOT-AS-CHILD: the previous root is now listed as a child (the exact null-parent crash at line 229)
/// - DUPLICATE: the same id twice in one tree (makes the engine's copy drift from Dart's)
/// Lines go to dart.log and the console, tagged "semantics". Start with [SemanticsProbe.start] in debug builds only.
class SemanticsProbe {
  SemanticsProbe._();

  static Map<int, int?> _parentOf = {};
  static int? _rootId;
  static int _frames = 0;
  static SemanticsHandle? _handle;

  static void start() {
    if (!kDebugMode) return;
    _handle ??= SemanticsBinding.instance.ensureSemantics(); // the tree exists even without a screen reader
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _check());
    });
    _log('probe started');
  }

  static void _log(String msg) {
    debugPrint('semantics: $msg');
    CrashLog.note('semantics $msg');
  }

  static String _describe(SemanticsNode n) {
    final d = n.getSemanticsData();
    final label = d.label.isNotEmpty ? d.label : (d.value.isNotEmpty ? d.value : d.tooltip);
    final short = label.length > 40 ? '${label.substring(0, 40)}…' : label;
    final rect = n.rect;
    return '#${n.id} "${short.replaceAll('\n', ' ')}" ${rect.width.toInt()}x${rect.height.toInt()}'
        '${n.isMergedIntoParent ? ' merged' : ''}${n.mergeAllDescendantsIntoThisNode ? ' mergesKids' : ''}';
  }

  static void _check() {
    _frames++;
    for (final view in RendererBinding.instance.renderViews) {
      final root = view.owner?.semanticsOwner?.rootSemanticsNode;
      if (root == null) continue;
      final parentOf = <int, int?>{root.id: null};
      final nodes = <int, SemanticsNode>{root.id: root};
      final dupes = <String>[];
      void walk(SemanticsNode n) {
        n.visitChildren((c) {
          if (nodes.containsKey(c.id)) {
            dupes.add('${_describe(c)} under #${n.id} and #${parentOf[c.id]}');
          }
          nodes[c.id] = c;
          parentOf[c.id] = n.id;
          walk(c);
          return true;
        });
      }

      walk(root);
      // The Windows bridge builds its tree from traversal order; a node missing there (or extra) breaks it.
      final traversalDiff = <String>[];
      for (final n in nodes.values) {
        final hit = <int>{};
        n.visitChildren((c) {
          hit.add(c.id);
          return true;
        });
        final trav = n.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder).map((c) => c.id).toSet();
        if (hit.length != trav.length || !hit.containsAll(trav)) {
          traversalDiff.add('${_describe(n)} children ${hit.toList()..sort()} traversal ${trav.toList()..sort()}');
        }
      }
      if (traversalDiff.isNotEmpty) _log('frame $_frames TRAVERSAL-DIFF: ${traversalDiff.take(10).join('; ')}');
      // Nodes no traversal list reaches: the ones the Windows bridge rejects ("X will not be in the tree").
      final reached = <int>{root.id};
      for (final n in nodes.values) {
        reached.addAll(n.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder).map((c) => c.id));
      }
      final orphans = nodes.keys.where((id) => !reached.contains(id)).toList();
      if (orphans.isNotEmpty && (_frames <= 3 || orphans.length != _lastOrphans)) {
        _log('frame $_frames TRAVERSAL-ORPHANS ${orphans.map((i) => _describe(nodes[i]!)).join('; ')}');
        _logPortals();
      }
      _lastOrphans = orphans.length;
      if (dupes.isNotEmpty) _log('frame $_frames DUPLICATE ids: ${dupes.join('; ')}');
      if (_rootId != null && _rootId != root.id) {
        _log('frame $_frames ROOT CHANGED #$_rootId -> #${root.id}');
      }
      if (_rootId != null && parentOf[_rootId] != null) {
        _log('frame $_frames ROOT-AS-CHILD old root #$_rootId is now under #${parentOf[_rootId]}');
      }
      // New ids with their parent, so ids in engine errors ("25 will not be in the tree") can be matched to widgets.
      final added = <String>[];
      final removed = _parentOf.keys.where((id) => !parentOf.containsKey(id)).toList();
      parentOf.forEach((id, parent) {
        if (!_parentOf.containsKey(id)) added.add('${_describe(nodes[id]!)} under #$parent');
      });
      if (added.isNotEmpty) _log('frame $_frames NEW ${added.length}: ${added.take(60).join('; ')}');
      if (removed.isNotEmpty && _frames > 1) _log('frame $_frames GONE ${removed.length}: ${removed.take(60).map((i) => '#$i').join(' ')}');
      final moves = <String>[];
      parentOf.forEach((id, parent) {
        final before = _parentOf[id];
        if (_parentOf.containsKey(id) && before != null && parent != null && before != parent) {
          moves.add('${_describe(nodes[id]!)} #$before -> #$parent (${_describe(nodes[parent]!)})');
        }
      });
      if (moves.isNotEmpty) _log('frame $_frames MOVE ${moves.length}: ${moves.take(8).join('; ')}');
      _parentOf = parentOf;
      _rootId = root.id;
      break; // one window
    }
  }

  static int _lastOrphans = 0;

  /// Every OverlayPortal in the widget tree with the widgets above it (which tooltip/menu it is).
  static void _logPortals() {
    final found = <String>[];
    void visit(Element e) {
      if (e.widget is OverlayPortal) {
        final chain = <String>[];
        e.visitAncestorElements((a) {
          final t = a.widget.runtimeType.toString();
          if (!t.startsWith('_') && chain.length < 7) chain.add(t);
          return chain.length < 7;
        });
        final w = e.widget as OverlayPortal;
        found.add('OverlayPortal showing=${w.controller.isShowing} in ${chain.join(' < ')}');
      }
      e.visitChildren(visit);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    _log('portals ${found.length}: ${found.where((s) => s.contains('showing=true')).join(' | ')}'
        '${found.any((s) => s.contains('showing=false')) ? ' (+${found.where((s) => s.contains('showing=false')).length} hidden)' : ''}');
  }

  static void stop() {
    _handle?.dispose();
    _handle = null;
  }
}
