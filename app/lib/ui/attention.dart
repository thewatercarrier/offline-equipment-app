/// "Needs attention": the open flags, explained in plain words. Only the lab
/// manager (after entering the PIN) can confirm or fix them. Confirming and
/// fixing are operations like any other: they work offline and sync later.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../services/app_state.dart';
import 'strings.dart';
import 'theme.dart';

/// The list of open flags, as slivers for a scroll view.
class AttentionSlivers extends StatelessWidget {
  const AttentionSlivers({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final flags = app.openFlags;
    if (flags.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final ordered = app.local!.ordered;
    final t = Theme.of(context);

    return SliverList.list(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(children: [
          Text('Needs attention',
              style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: Palette.rejected)),
          const SizedBox(width: 8),
          Tag('${flags.length}', Palette.rejected),
          const Spacer(),
          TextButton.icon(
            onPressed: () => app.managerUnlocked ? app.lockManager() : askManagerPin(context),
            icon: Icon(app.managerUnlocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded, size: 16),
            label: Text(app.managerUnlocked ? 'Manager · tap to lock' : 'Unlock'),
          ),
        ]),
      ),
      for (final f in flags)
        Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          decoration: BoxDecoration(
            color: Palette.rejected.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.flag_rounded, size: 18, color: Palette.rejected),
              const SizedBox(width: 6),
              Expanded(
                child: Text(flagTitles[f.kind] ?? f.kind,
                    style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              Text(f.opId, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ]),
            const SizedBox(height: 4),
            Text(describeFlag(f, app.setup!, ordered), style: t.textTheme.bodyMedium),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(spacing: 4, children: [
                if (_canFix(f))
                  TextButton(onPressed: () => _fix(context, f), child: const Text('Fix')),
                TextButton(onPressed: () => _confirm(context, f), child: const Text('Confirm')),
              ]),
            ),
          ]),
        ),
    ]);
  }

  static bool _canFix(Flag f) =>
      f.kind == FlagKind.doubleCheckout ||
      f.kind == FlagKind.returnNotOnLoan ||
      f.kind == FlagKind.negativeStock;

  static Future<bool> _ensureManager(BuildContext context) async {
    final app = AppScope.read(context);
    if (app.managerUnlocked) {
      app.touchManager();
      return true;
    }
    return askManagerPin(context);
  }

  static Future<void> _confirm(BuildContext context, Flag f) async {
    if (!await _ensureManager(context) || !context.mounted) return;
    await AppScope.read(context).record(OperationRequest(type: OpType.resolve, ref: f.id));
  }

  static Future<void> _fix(BuildContext context, Flag f) async {
    if (!await _ensureManager(context) || !context.mounted) return;
    final app = AppScope.read(context);
    final OperationRequest? req;
    if (f.kind == FlagKind.negativeStock) {
      final n = await _askCount(context, f);
      req = n == null
          ? null
          : OperationRequest(type: OpType.resolve, ref: f.id, supply: f.supply, quantity: n);
    } else {
      final holder = await _askHolder(context, app, f);
      req = holder == null
          ? null
          : OperationRequest(
              type: OpType.resolve,
              ref: f.id,
              equipment: f.equipment,
              user: holder.isEmpty ? null : holder);
    }
    if (req != null) await app.record(req);
  }

  /// Returns a user id, "" for nobody, or null if cancelled.
  static Future<String?> _askHolder(BuildContext context, AppState app, Flag f) {
    final s = app.setup!;
    final name = s.equipment.where((e) => e.id == f.equipment).firstOrNull?.name ?? f.equipment;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Who has the $name right now?', style: Theme.of(ctx).textTheme.titleMedium),
          ),
          for (final u in s.users)
            ListTile(
              leading: CircleAvatar(child: Text(u.name.characters.first)),
              title: Text(u.name),
              onTap: () => Navigator.pop(ctx, u.id),
            ),
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined, size: 18)),
            title: const Text('Nobody, it is on the shelf'),
            onTap: () => Navigator.pop(ctx, ''),
          ),
        ]),
      ),
    );
  }

  static Future<int?> _askCount(BuildContext context, Flag f) async {
    final c = TextEditingController();
    final s = AppScope.read(context).setup!;
    final name = s.supplies.where((x) => x.id == f.supply).firstOrNull?.name ?? f.supply;
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Count the shelf'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'How many: $name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    final n = int.tryParse(text ?? '');
    return n != null && n >= 0 ? n : null;
  }
}

/// Asks for the manager PIN. Returns true if it unlocked.
Future<bool> askManagerPin(BuildContext context) async {
  final app = AppScope.read(context);
  if (!app.hasManagerPin) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No manager PIN is set in the setup file (manager_pin_sha256).')));
    return false;
  }
  final c = TextEditingController();
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          if (app.unlockManager(c.text.trim())) {
            Navigator.pop(ctx, true);
          } else {
            setState(() => error = 'Wrong PIN');
          }
        }

        return AlertDialog(
          title: const Text('Lab manager'),
          content: TextField(
            controller: c,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'PIN', errorText: error),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: submit, child: const Text('Unlock')),
          ],
        );
      },
    ),
  );
  return ok == true;
}
