/// Inventory (the local view), the "Needs attention" list and the
/// operation log. Operations saved offline, synced operations and operations
/// with an open flag get different colors and tags.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'attention.dart';
import 'strings.dart';
import 'theme.dart';

enum StatusSection { inventory, log }

class StatusPanel extends StatelessWidget {
  final StatusSection? only;
  const StatusPanel({super.key, this.only});

  @override
  Widget build(BuildContext context) {
    return switch (only) {
      StatusSection.inventory => const _Inventory(),
      StatusSection.log => const _Log(),
      null => const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 6, child: _Inventory()),
          SizedBox(height: 12),
          Expanded(flex: 5, child: _Log()),
        ]),
    };
  }
}

class _Header extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const _Header(this.text, {this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 2),
        child: Row(children: [
          Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const Spacer(),
          ?trailing,
        ]),
      );
}

// ------------------------------------------------------------------ inventory

class _Inventory extends StatelessWidget {
  const _Inventory();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.setup!;
    final d = app.device!;
    final local = app.local!.inventory;
    // Anything that differs from what the server knows is "not synced yet".
    final known = d.replayer.replay(d.known).inventory;
    final flagged = <String>{
      for (final f in app.openFlags) ...[?f.equipment, ?f.supply]
    };
    final t = Theme.of(context);

    return Card(
      child: ListView(padding: const EdgeInsets.only(bottom: 8), children: [
        const _Header('Equipment'),
        for (final e in s.equipment)
          ListTile(
            dense: true,
            visualDensity: const VisualDensity(vertical: -3),
            leading: Icon(
              local.equipment[e.id] == null ? Icons.check_box_outline_blank_rounded : Icons.person_rounded,
              color: local.equipment[e.id] == null ? t.colorScheme.onSurfaceVariant : t.colorScheme.primary,
            ),
            title: Text(e.name),
            subtitle: Text('${e.id} · ${s.user(local.equipment[e.id])?.name ?? 'Available'}'),
            trailing: flagged.contains(e.id)
                ? const Tag('Check', Palette.rejected, icon: Icons.flag_rounded)
                : local.equipment[e.id] != known.equipment[e.id]
                    ? const Tag('Local', Palette.local, icon: Icons.cloud_off_rounded)
                    : null,
          ),
        const _Header('Supplies'),
        for (final x in s.supplies)
          ListTile(
            dense: true,
            visualDensity: const VisualDensity(vertical: -3),
            leading: Icon(Icons.layers_rounded, color: t.colorScheme.onSurfaceVariant),
            title: Text(x.name),
            subtitle: Text(x.id),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (flagged.contains(x.id)) ...[
                const Tag('Check', Palette.rejected, icon: Icons.flag_rounded),
                const SizedBox(width: 10),
              ] else if (local.stock[x.id] != known.stock[x.id]) ...[
                const Tag('Local', Palette.local, icon: Icons.cloud_off_rounded),
                const SizedBox(width: 10),
              ],
              Text('${local.stock[x.id]}',
                  style: t.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: (local.stock[x.id] ?? 0) < 0 ? Palette.rejected : null)),
            ]),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ log

class _Log extends StatelessWidget {
  const _Log();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final d = app.device!;
    final s = app.setup!;
    // Operations that raised a flag that is still open.
    final flaggedOps = {for (final f in app.openFlags) f.opId};
    final server = d.replayer.sort(d.known).reversed.toList(); // newest on top

    return Card(
      child: CustomScrollView(slivers: [
        const AttentionSlivers(),
        SliverToBoxAdapter(
          child: _Header('Pending operations',
              trailing: Tag('${d.pending.length}', d.pending.isEmpty ? Palette.accepted : Palette.local)),
        ),
        if (d.pending.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Every operation has reached the server.'),
            ),
          ),
        SliverList.list(children: [
          for (final op in d.pending.reversed)
            _OperationRow(
              operation: op,
              setup: s,
              tag: flaggedOps.contains(op.opId)
                  ? const Tag('Local · Check', Palette.rejected, icon: Icons.flag_rounded)
                  : const Tag('Local', Palette.local, icon: Icons.cloud_off_rounded),
            ),
        ]),
        SliverToBoxAdapter(
          child: _Header('Synced log', trailing: Tag('${server.length}', Theme.of(context).colorScheme.primary)),
        ),
        SliverList.list(children: [
          for (final op in server)
            _OperationRow(
              operation: op,
              setup: s,
              thisDevice: op.device == d.id,
              tag: flaggedOps.contains(op.opId)
                  ? const Tag('Check', Palette.rejected, icon: Icons.flag_rounded)
                  : const Tag('Synced', Palette.accepted, icon: Icons.cloud_done_rounded),
            ),
        ]),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ]),
    );
  }
}

class _OperationRow extends StatelessWidget {
  final Operation operation;
  final Setup setup;
  final Widget tag;
  final bool thisDevice;
  const _OperationRow({required this.operation, required this.setup, required this.tag, this.thisDevice = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final op = operation;
    final icon = switch (op.type) {
      OpType.checkout => Icons.north_east_rounded,
      OpType.returnItem => Icons.south_west_rounded,
      OpType.consume => Icons.remove_rounded,
      OpType.recount => Icons.fact_check_outlined,
      OpType.resolve => Icons.task_alt_rounded,
      _ => Icons.add_rounded,
    };
    final what = switch (op.type) {
      OpType.checkout => '${op.equipment} → ${setup.user(op.user)?.name ?? op.user}',
      OpType.returnItem => '${op.equipment} returned',
      OpType.consume => '${op.supply} −${op.quantity}',
      OpType.recount => '${op.supply} counted: ${op.quantity}',
      OpType.resolve => describeResolution(op, setup),
      _ => '${op.supply} +${op.quantity}',
    };
    return ListTile(
      dense: true,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: t.colorScheme.surface,
        child: Icon(icon, size: 18),
      ),
      title: Text(what),
      subtitle: Text('${op.opId} · ${whenAndWhere(op, setup)}${thisDevice ? ' (this tablet)' : ''}'),
      trailing: tag,
    );
  }
}
