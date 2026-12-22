/// Operation screen: checkout and return with a QR code (few taps), use and
/// restock by picking from a list. The result shows up right away on the
/// same screen.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../services/app_state.dart';
import 'qr_input.dart';
import 'strings.dart';
import 'theme.dart';

class OperationPanel extends StatefulWidget {
  const OperationPanel({super.key});
  @override
  State<OperationPanel> createState() => _OperationPanelState();
}

class _OperationPanelState extends State<OperationPanel> {
  String _type = OpType.checkout;
  String? _user; // the last person picked for a checkout stays selected
  String? _supply;
  int _quantity = 1;
  final _qrKey = GlobalKey<QrInputState>();

  Future<void> _record(OperationRequest req) async {
    final app = AppScope.read(context);
    var r = await app.record(req);
    if (r.isWarning) {
      // The tablet's view disagrees. The person holding the item may know
      // better, so they can save anyway; the log will flag it if needed.
      final go = await _askSaveAnyway(r.code!);
      if (!mounted) return;
      if (go) {
        r = await app.record(OperationRequest(
            type: req.type,
            qr: req.qr,
            user: req.user,
            supply: req.supply,
            quantity: req.quantity,
            force: true));
      } else {
        app.cancelWarning(r);
      }
    }
    if (r.succeeded) {
      HapticFeedback.mediumImpact();
      if (OpType.usesSupply(req.type)) setState(() => _quantity = 1);
    } else {
      HapticFeedback.heavyImpact();
    }
  }

  Future<bool> _askSaveAnyway(String code) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.help_outline_rounded),
        title: Text(describeCode(code)),
        content: const Text('This tablet may be out of date. If what you see in front of you is '
            'different, save anyway: it will be recorded, and the lab manager will be asked to '
            'check it if it doesn\'t add up.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save anyway')),
        ],
      ),
    );
    return yes == true;
  }

  void _onQr(String qr) {
    if (_type == OpType.checkout) {
      _record(OperationRequest(type: OpType.checkout, qr: qr, user: _user));
    } else {
      _record(OperationRequest(type: OpType.returnItem, qr: qr));
    }
  }

  /// The object of the hint: "the equipment for Alice Carter" / "the equipment being returned".
  String _target(Setup s) {
    if (_type != OpType.checkout) return 'the equipment being returned';
    final name = s.user(_user)?.name;
    return name == null ? 'the equipment to check out' : 'the equipment for $name';
  }

  /// Demo codes you can tap in manual entry, plus one code with deliberately
  /// broken check digits. Same as the ones in the QR gallery.
  static List<(String, bool)> _demoCodes(Setup s) => [
        for (final e in s.equipment) (qrText(e.id), true),
        if (s.equipment.isNotEmpty)
          ('EQP-${s.equipment.first.id}-'
              '${((int.parse(checkDigits(s.equipment.first.id)) + 73) % 100).toString().padLeft(2, '0')}', false),
      ];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.setup!;
    _user ??= s.users.isEmpty ? null : s.users.first.id;
    _supply ??= s.supplies.isEmpty ? null : s.supplies.first.id;
    final local = app.local!.inventory;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Operation types: separate, rounded buttons.
      Row(children: [
        for (final (i, (type, label)) in const [
          (OpType.checkout, 'Checkout'),
          (OpType.returnItem, 'Return'),
          (OpType.consume, 'Use'),
          (OpType.restock, 'Restock'),
        ].indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _TypeButton(label: label, selected: _type == type, onTap: () => setState(() => _type = type))),
        ],
      ]),
      const SizedBox(height: 12),
      if (_type == OpType.checkout) ...[
        _UserPicker(
          selected: _user,
          inventory: local,
          onPick: (id) => setState(() => _user = id),
        ),
        const SizedBox(height: 10),
      ],
      Expanded(
        child: LayoutBuilder(builder: (context, k) {
          final content = OpType.usesEquipment(_type)
            ? QrInput(
                key: _qrKey,
                onQr: _onQr,
                cameraHint: 'Point the camera at the QR code of ${_target(s)}',
                manualHint: 'Type the QR code of ${_target(s)}',
                demoCodes: _demoCodes(s),
              )
            : _SupplyPanel(
                type: _type,
                selected: _supply,
                quantity: _quantity,
                inventory: local,
                onPick: (id) => setState(() => _supply = id),
                onQuantity: (n) => setState(() => _quantity = n),
                onSave: () => _record(OperationRequest(type: _type, supply: _supply, quantity: _quantity)),
              );
          // On phones and portrait tablets the QR box is square (the QR is
          // square too) and the result banner sits right below it. On
          // landscape tablets it fills the space.
          // Card: header row + square view + hint (~height = width + 70).
          final square = OpType.usesEquipment(_type) && k.maxHeight >= k.maxWidth + 220;
          if (!square) {
            final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: content),
              const SizedBox(height: 10),
              const ResultBanner(),
              const SizedBox(height: 4),
            ]);
            // When cards above take most of a phone screen, keep a usable
            // minimum height and let the area scroll instead of overflowing.
            const minHeight = 380.0;
            if (k.maxHeight >= minHeight) return column;
            return SingleChildScrollView(child: SizedBox(height: minHeight, child: column));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: k.maxWidth + 70, child: content),
            const SizedBox(height: 10),
            const ResultBanner(),
          ]);
        }),
      ),
    ]);
  }
}

// ------------------------------------------------------------- type button

class _TypeButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _TypeButton({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? t.colorScheme.primary : Surfaces.of(context).card,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Text(label,
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: selected ? t.colorScheme.onPrimary : t.colorScheme.onSurface)),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- user picker

class _UserPicker extends StatelessWidget {
  final String? selected;
  final Inventory inventory;
  final ValueChanged<String> onPick;
  const _UserPicker({required this.selected, required this.inventory, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).setup!;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: s.users.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final u = s.users[i];
          final held = inventory.heldBy(u.id);
          final limit = s.roles[u.role] ?? 0;
          final isSelected = u.id == selected;
          final t = Theme.of(context);
          return ChoiceChip(
            showCheckmark: false,
            selected: isSelected,
            onSelected: (_) => onPick(u.id),
            selectedColor: t.colorScheme.surface,
            side: BorderSide(
                color: isSelected ? t.colorScheme.primary : Surfaces.of(context).line, width: isSelected ? 1.6 : 1),
            avatar: CircleAvatar(
              backgroundColor: isSelected ? t.colorScheme.primary : Surfaces.of(context).card,
              foregroundColor: isSelected ? t.colorScheme.onPrimary : t.colorScheme.onSurface,
              child: Text(u.name.characters.first, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            label: Text.rich(TextSpan(children: [
              TextSpan(text: u.name, style: TextStyle(fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500)),
              TextSpan(
                  text: '  $held/$limit',
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
            ])),
            tooltip: '${u.role} · holds $held, limit $limit',
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------- supply panel

class _SupplyPanel extends StatelessWidget {
  final String type;
  final String? selected;
  final int quantity;
  final Inventory inventory;
  final ValueChanged<String> onPick;
  final ValueChanged<int> onQuantity;
  final VoidCallback onSave;
  const _SupplyPanel({
    required this.type,
    required this.selected,
    required this.quantity,
    required this.inventory,
    required this.onPick,
    required this.onQuantity,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).setup!;
    final t = Theme.of(context);
    final consume = type == OpType.consume;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: GridView.extent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.6,
          children: [
            for (final x in s.supplies)
              _SupplyCard(
                name: x.name,
                id: x.id,
                stock: inventory.stock[x.id] ?? 0,
                selected: x.id == selected,
                onTap: () => onPick(x.id),
              ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(children: [
            const SizedBox(width: 8),
            Text('Quantity', style: t.textTheme.titleMedium),
            const Spacer(),
            IconButton.filledTonal(
              onPressed: quantity > 1 ? () => onQuantity(quantity - 1) : null,
              icon: const Icon(Icons.remove_rounded),
            ),
            SizedBox(
              width: 56,
              child: Text('$quantity', textAlign: TextAlign.center,
                  style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
            IconButton.filledTonal(
              onPressed: () => onQuantity(quantity + 1),
              icon: const Icon(Icons.add_rounded),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: selected == null ? null : onSave,
        icon: Icon(consume ? Icons.remove_circle_rounded : Icons.add_circle_rounded),
        label: Text(consume ? 'Use $quantity' : 'Add $quantity to stock'),
      ),
    ]);
  }
}

class _SupplyCard extends StatelessWidget {
  final String name, id;
  final int stock;
  final bool selected;
  final VoidCallback onTap;
  const _SupplyCard({required this.name, required this.id, required this.stock, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: selected ? t.colorScheme.primary : Colors.transparent, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
            const Spacer(),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('$stock', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('in stock', style: t.textTheme.bodySmall),
              ),
              const Spacer(),
              Text(id, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- result banner

/// The result of the last operation. A local save (not on the server yet) is
/// amber, a rejection is red; the code and its description are shown.
class ResultBanner extends StatelessWidget {
  const ResultBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = app.lastOperation;
    final t = Theme.of(context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(a),
          child: c,
        ),
      ),
      child: r == null
          ? SizedBox(
              key: const ValueKey('empty'),
              height: 64,
              child: Center(
                child: Text('Operation results will show up here',
                    style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
              ),
            )
          : _banner(context, app, r),
    );
  }

  Widget _banner(BuildContext context, AppState app, OperationResult r) {
    final t = Theme.of(context);
    var color = r.succeeded || r.isWarning ? Palette.local : Palette.rejected;
    final String title;
    final String body;
    Widget? tag;
    if (r.succeeded) {
      final op = r.operation!;
      title = '${typeNames[op.type]} saved · ${op.opId}';
      final d = app.device!;
      final waiting = d.pending.any((x) => x.opId == op.opId);
      final flagged = app.openFlags.any((f) => f.opId == op.opId);
      final String status;
      if (flagged) {
        color = Palette.rejected;
        status = 'Recorded, but needs a check (see Needs attention)';
        tag = const Tag('Check', Palette.rejected, icon: Icons.flag_rounded);
      } else if (waiting) {
        status = 'Saved on this tablet, not sent yet';
        tag = const Tag('Local', Palette.local, icon: Icons.cloud_off_rounded);
      } else {
        color = Palette.accepted;
        status = 'Synced with the server';
        tag = const Tag('Synced', Palette.accepted, icon: Icons.cloud_done_rounded);
      }
      body = '${_describe(app.setup!, op)}\n$status · ${formatTime(op.at)}';
    } else if (r.isWarning) {
      title = '${typeNames[r.type] ?? r.type} not saved · ${r.code}';
      body = '${describeCode(r.code!)} Nothing was saved.';
    } else {
      title = '${typeNames[r.type] ?? r.type} rejected · ${r.code}';
      body = describeCode(r.code!);
    }
    return Card(
      key: ValueKey(r.time),
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(children: [
          Icon(r.succeeded ? Icons.check_circle_rounded : r.isWarning ? Icons.info_rounded : Icons.error_rounded,
              color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.textTheme.titleSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(body, style: t.textTheme.bodyMedium),
            ]),
          ),
          ?tag,
        ]),
      ),
    );
  }

  static String _describe(Setup s, Operation op) {
    String equipment(String? id) {
      for (final e in s.equipment) {
        if (e.id == id) return '${e.name} ($id)';
      }
      return id ?? '';
    }

    String supply(String? id) {
      for (final x in s.supplies) {
        if (x.id == id) return x.name;
      }
      return id ?? '';
    }

    return switch (op.type) {
      OpType.checkout => '${equipment(op.equipment)} → ${s.user(op.user)?.name}',
      OpType.returnItem => '${equipment(op.equipment)} returned',
      OpType.consume => '${supply(op.supply)} −${op.quantity}',
      OpType.recount => '${supply(op.supply)} counted: ${op.quantity}',
      OpType.resolve => describeResolution(op, s),
      _ => '${supply(op.supply)} +${op.quantity}',
    };
  }
}
