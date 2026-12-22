/// Test panel for demos: change the network type and battery level by hand,
/// and trigger a lost response or a crash while saving. A value set here is
/// used instead of the value read from the operating system.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'qr_gallery.dart';
import 'strings.dart';
import 'theme.dart';

Future<void> openTestPanel(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      // The panel never covers the status bar at the top: the status bar
      // should be visible on every screen, and it updates live as the network
      // or battery is changed here.
      constraints: BoxConstraints(
        maxWidth: 560,
        maxHeight: MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - 84,
      ),
      builder: (_) => const _TestPanel(),
    );

class _TestPanel extends StatelessWidget {
  const _TestPanel();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final systemNetwork = networkNames[s.sensors.network];
    final systemBattery = s.sensors.battery == null ? 'unknown' : '${s.sensors.battery}%';
    final threshold = s.setup!.settings.batteryThreshold;

    Widget section(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Text(text, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary)),
        );

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Text('Test panel', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        Text('Values set here replace the ones read from the operating system.',
            style: t.textTheme.bodySmall),

        section('NETWORK · system: $systemNetwork'),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'SYSTEM', label: Text('System')),
            ButtonSegment(value: Network.wifi, label: Text('Wi-Fi')),
            ButtonSegment(value: Network.mobile, label: Text('Mobile')),
            ButtonSegment(value: Network.none, label: Text('None')),
          ],
          selected: {s.networkOverride ?? 'SYSTEM'},
          onSelectionChanged: (v) => s.setNetworkOverride(v.first == 'SYSTEM' ? null : v.first),
        ),

        section('BATTERY · system: $systemBattery · threshold $threshold%'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Set battery level by hand'),
          value: s.batteryOverride != null,
          onChanged: (v) => s.setBatteryOverride(v ? s.battery : null),
        ),
        if (s.batteryOverride != null)
          Row(children: [
            Expanded(
              child: Slider(
                value: s.batteryOverride!.toDouble(),
                min: 0,
                max: 100,
                divisions: 20,
                label: '${s.batteryOverride}%',
                onChanged: (v) => s.setBatteryOverride(v.round()),
              ),
            ),
            SizedBox(
              width: 52,
              child: Text('${s.batteryOverride}%',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: s.batteryOverride! < threshold ? Palette.rejected : null)),
            ),
          ]),

        section('TABLET CLOCK'),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 0, label: Text('Correct')),
            ButtonSegment(value: 1, label: Text('+1 hour')),
            ButtonSegment(value: 24, label: Text('+1 day')),
          ],
          selected: {s.clockOffset.inHours},
          onSelectionChanged: (v) => s.setClockOffset(Duration(hours: v.first)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 4),
          child: Text('A clock ahead of the server gets flagged after sync.',
              style: t.textTheme.bodySmall),
        ),

        section('TRIGGER A FAILURE'),
        Card(
          child: Column(children: [
            SwitchListTile(
              secondary: const Icon(Icons.call_missed_outgoing_rounded),
              title: const Text('Lose the response of the next sync'),
              subtitle: const Text('The request reaches the server; the response is dropped.'),
              value: s.loseNextResponse,
              onChanged: s.setLoseNextResponse,
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              secondary: const Icon(Icons.power_settings_new_rounded),
              title: const Text('Crash while saving the next operation'),
              subtitle: const Text(
                  'The app kills itself before it finishes writing to the database.'),
              value: s.crashOnNextSave,
              onChanged: s.setCrashOnNextSave,
            ),
          ]),
        ),

        section('DEMO'),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.qr_code_2_rounded),
              title: const Text('Show QR codes'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const QrGallery())),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Reload setup data from the server'),
              subtitle: Text(_settingsSummary(s.setup!.settings)),
              onTap: () async {
                final m = ScaffoldMessenger.of(context);
                try {
                  await s.refreshSetup();
                  m.showSnackBar(const SnackBar(content: Text('Setup data reloaded.')));
                } catch (_) {
                  m.showSnackBar(const SnackBar(content: Text('Could not reach the server.')));
                }
              },
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.dns_rounded),
              title: const Text('Server address'),
              subtitle: Text(s.client.url),
              onTap: () => _editAddress(context),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Palette.rejected),
              title: const Text('Delete this device\'s local data', style: TextStyle(color: Palette.rejected)),
              onTap: () => _reset(context),
            ),
          ]),
        ),
      ],
    );
  }

  static String _settingsSummary(Settings x) =>
      'battery threshold ${x.batteryThreshold}% · mobile batch ${x.mobileBatch} · '
      'backoff ${x.initialBackoffS}–${x.maxBackoffS}s · max clock skew ${x.maxClockSkewS}s';

  Future<void> _editAddress(BuildContext context) async {
    final s = AppScope.read(context);
    final c = TextEditingController(text: s.client.url);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server address'),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.url),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (url != null && url.isNotEmpty) await s.changeServerUrl(url);
  }

  Future<void> _reset(BuildContext context) async {
    final s = AppScope.read(context);
    final nav = Navigator.of(context);
    // This deletion cannot be undone, so a single confirmation dialog is shown on purpose.
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete local data?'),
        content: Text('${s.pendingCount} pending operations will be lost without ever reaching the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.rejected),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) {
      nav.pop();
      await s.resetDevice();
    }
  }
}
