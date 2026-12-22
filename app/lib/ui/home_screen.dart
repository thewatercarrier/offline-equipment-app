/// Home screen. There are three layouts:
///  - landscape tablet: two columns (actions | inventory and log),
///  - portrait tablet: actions on top, inventory and log side by side below,
///  - phone: bottom tabs.
/// The status bar and the sync result are visible in every layout.
library;

import 'dart:async';

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../services/app_state.dart';
import 'attention.dart';
import 'lab_icon.dart';
import 'operation_panel.dart';
import 'status_panel.dart';
import 'strings.dart';
import 'test_panel.dart';
import 'theme.dart';

enum Layout { phone, portraitTablet, landscapeTablet }

/// An 11" iPad in portrait is 834 pt wide: with two columns the right column
/// got so narrow that log rows wrapped onto three lines, and with tabs the
/// camera area took up the screen for nothing. So portrait tablets get their
/// own layout.
Layout pickLayout(Size s) {
  if (s.width >= 1000) return Layout.landscapeTablet;
  if (s.shortestSide >= 600) return Layout.portraitTablet;
  return Layout.phone;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          const StatusBar(),
          const SyncCard(),
          Expanded(
            child: LayoutBuilder(builder: (context, k) {
              final layout = pickLayout(MediaQuery.sizeOf(context));
              if (layout == Layout.portraitTablet) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 11, child: OperationPanel()),
                    SizedBox(height: 16),
                    Expanded(
                      flex: 9,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(flex: 9, child: StatusPanel(only: StatusSection.inventory)),
                        SizedBox(width: 16),
                        Expanded(flex: 11, child: StatusPanel(only: StatusSection.log)),
                      ]),
                    ),
                  ]),
                );
              }
              if (layout == Layout.landscapeTablet) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 11, child: OperationPanel()),
                    SizedBox(width: 16),
                    Expanded(flex: 9, child: StatusPanel()),
                  ]),
                );
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: IndexedStack(index: _tab, children: const [
                  OperationPanel(),
                  StatusPanel(only: StatusSection.inventory),
                  StatusPanel(only: StatusSection.log),
                ]),
              );
            }),
          ),
        ]),
      ),
      bottomNavigationBar: LayoutBuilder(builder: (context, k) {
        if (pickLayout(MediaQuery.sizeOf(context)) != Layout.phone) return const SizedBox.shrink();
        final pending = AppScope.of(context).pendingCount;
        return NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            const NavigationDestination(icon: Icon(Icons.qr_code_scanner_rounded), label: 'Actions'),
            const NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Inventory'),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: pending > 0,
                label: Text('$pending'),
                backgroundColor: Palette.local,
                child: const Icon(Icons.receipt_long_rounded),
              ),
              label: 'Log',
            ),
          ],
        );
      }),
    );
  }
}

// =================================================================== status bar

/// Lab icon and device; network type, battery level, pending count and the
/// sync button. When something needs attention (no connection, low battery,
/// pending operations) the whole badge takes the status color.
class StatusBar extends StatelessWidget {
  const StatusBar({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final d = s.device!;
    final t = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final wait = s.secondsUntilRetry;

    final networkIcon = switch (s.network) {
      Network.wifi => Icons.wifi_rounded,
      Network.mobile => Icons.signal_cellular_alt_rounded,
      _ => Icons.wifi_off_rounded,
    };
    final threshold = s.setup!.settings.batteryThreshold;
    final pending = s.pendingCount;
    final flags = s.openFlags.length;

    return Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 14 : 16, 8, narrow ? 2 : 8, 6),
      child: Row(children: [
        LabIcon(d.info.name, size: narrow ? 30 : 40),
        SizedBox(width: narrow ? 8 : 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.id,
                style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.05)),
            if (!narrow)
              Text(d.info.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ]),
        ),
        _Indicator(
          icon: networkIcon,
          text: narrow ? null : networkNames[s.network],
          alert: s.network == Network.none ? Palette.rejected : null,
          overridden: s.networkOverride != null,
        ),
        _Indicator(
          icon: s.battery < threshold ? Icons.battery_alert_rounded : Icons.battery_std_rounded,
          text: s.batteryUnknown ? '—' : '${s.battery}%',
          alert: s.battery < threshold ? Palette.rejected : null,
          overridden: s.batteryOverride != null,
        ),
        _Indicator(
          icon: Icons.cloud_upload_outlined,
          text: narrow ? '$pending' : '$pending pending',
          alert: pending > 0 ? Palette.local : null,
          tooltip: 'Pending operations',
        ),
        if (flags > 0)
          _Indicator(
            icon: Icons.flag_rounded,
            text: narrow ? '$flags' : '$flags to check',
            alert: Palette.rejected,
            tooltip: 'Needs attention',
          ),
        const SizedBox(width: 4),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 38),
            padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 14),
            textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          ),
          onPressed: s.syncing ? null : () => s.sync(),
          child: s.syncing
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.sync_rounded, size: 18),
                  if (wait > 0) ...[const SizedBox(width: 6), Text('${wait}s')]
                  else if (!narrow) ...[const SizedBox(width: 6), const Text('Sync now')],
                ]),
        ),
        IconButton(
          visualDensity: narrow ? VisualDensity.compact : null,
          tooltip: 'Test panel',
          icon: const Icon(Icons.science_outlined),
          onPressed: () => openTestPanel(context),
        ),
      ]),
    );
  }
}

/// One indicator in the status bar. Normally a thin outlined badge; when
/// [alert] is given, the whole badge takes that color.
class _Indicator extends StatelessWidget {
  final IconData icon;
  final String? text;
  final Color? alert;
  final bool overridden;
  final String? tooltip;
  const _Indicator({required this.icon, this.text, this.alert, this.overridden = false, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final y = Surfaces.of(context);
    final color = alert ?? Theme.of(context).colorScheme.onSurface;
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final w = Container(
      margin: EdgeInsets.symmetric(horizontal: narrow ? 2 : 3),
      padding: EdgeInsets.symmetric(horizontal: narrow ? 6 : 9, vertical: 6),
      decoration: ShapeDecoration(
        shape: StadiumBorder(side: BorderSide(color: alert == null ? y.line : Colors.transparent)),
        color: alert?.withValues(alpha: 0.13),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 17, color: color),
        if (text != null) ...[
          const SizedBox(width: 4),
          Text(text!, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
        ],
        if (overridden)
          // The value comes from the test panel.
          Padding(
            padding: const EdgeInsets.only(left: 3),
            child: Icon(Icons.science_rounded, size: 11, color: color),
          ),
      ]),
    );
    return tooltip == null ? w : Tooltip(message: tooltip!, child: w);
  }
}

// =================================================================== sync card

/// The result of the last sync. New flags get a separate card that says,
/// in plain words, what needs to be checked.
class SyncCard extends StatefulWidget {
  const SyncCard({super.key});
  @override
  State<SyncCard> createState() => _SyncCardState();
}

class _SyncCardState extends State<SyncCard> {
  SyncResult? _dismissed;
  SyncResult? _last;
  Timer? _autoHide;

  @override
  void dispose() {
    _autoHide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).lastSync;
    if (!identical(s, _last)) {
      _last = s;
      _autoHide?.cancel();
      // Only a SUCCESSFUL sync card with no new flags hides by itself; error
      // cards stay so the retry countdown can be followed. A sync with
      // duplicates (after a lost response) is worth showing too.
      if (s != null && s.succeeded && s.summary!.flagsOpened.isEmpty && s.summary!.duplicates == 0) {
        _autoHide = Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _dismissed = s);
        });
      }
    }
    final visible = s != null && !identical(s, _dismissed);
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      child: !visible
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: _content(context, s, () => setState(() => _dismissed = s)),
            ),
    );
  }

  Widget _content(BuildContext context, SyncResult s, VoidCallback dismiss) {
    final t = Theme.of(context);
    final closeButton = IconButton(
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.close_rounded, size: 18),
      onPressed: dismiss,
    );
    final prefix = s.automatic ? 'Auto sync · ' : '';

    if (!s.succeeded) {
      final postponed = s.code == Code.lowBattery || s.code == Code.retryTooEarly;
      final color = postponed ? Palette.local : Palette.rejected;
      final app = AppScope.of(context);
      final wait = app.secondsUntilRetry;
      final d = app.device!;
      // For network errors, show which error this is and the computed wait.
      final networkError = s.code == Code.noConnection || s.code == Code.responseLost;
      final details = [
        describeCode(s.code!),
        if (networkError && d.errorCount > 0)
          'Network error #${d.errorCount} · wait ${d.backoff(d.errorCount)}s.',
        if (wait > 0) 'Next try in ${wait}s.' else if (networkError) 'You can try again now.',
      ].join(' ');
      return Card(
        color: color.withValues(alpha: 0.10),
        child: ListTile(
          leading: Icon(postponed ? Icons.schedule_rounded : Icons.cloud_off_rounded, color: color),
          title: Text('$prefix${s.code}', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          subtitle: Text(details),
          trailing: closeButton,
        ),
      );
    }

    final o = s.summary!;
    final app = AppScope.of(context);
    final narrow = pickLayout(MediaQuery.sizeOf(context)) == Layout.phone;
    // Only the new flags that are still open: one resolved since then
    // (here or on another tablet) drops off the card.
    final stillOpen = {for (final f in app.openFlags) f.id};
    final opened = [for (final f in o.flagsOpened) if (stillOpen.contains(f.id)) f];
    Widget count(String label, int n, [Color? color]) => Padding(
          padding: const EdgeInsets.only(right: 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$n', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: color)),
            Text(label, style: t.textTheme.bodySmall),
          ]),
        );

    return Column(mainAxisSize: MainAxisSize.min, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Row(children: [
            const Icon(Icons.cloud_done_rounded, color: Palette.accepted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${prefix}Synced', style: t.textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(children: [
                  count('sent', o.sent),
                  if (o.duplicates > 0) count('duplicates', o.duplicates),
                  count('received', o.received),
                  count('still pending', o.remaining, o.remaining > 0 ? Palette.local : null),
                  if (o.flagsClosed.isNotEmpty) count('resolved', o.flagsClosed.length, Palette.accepted),
                ]),
              ]),
            ),
            closeButton,
          ]),
        ),
      ),
      if (opened.isNotEmpty) ...[
        const SizedBox(height: 6),
        Card(
          color: Palette.rolledBack.withValues(alpha: 0.12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.flag_rounded, color: Palette.rolledBack),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(opened.length == 1 ? '1 new thing to check' : '${opened.length} new things to check',
                      style: t.textTheme.titleSmall?.copyWith(color: Palette.rolledBack, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  if (!narrow)
                    Text('Everything was recorded. These don\'t add up and need a person to look at them.',
                        style: t.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  for (final f in opened)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: '${flagTitles[f.kind] ?? f.kind}: ',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                          TextSpan(text: describeFlag(f, app.setup!, app.local!.ordered)),
                        ]),
                        // On a phone the full text is in the Log tab.
                        maxLines: narrow ? 2 : null,
                        overflow: narrow ? TextOverflow.ellipsis : null,
                      ),
                    ),
                  if (!app.managerUnlocked)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => askManagerPin(context),
                        icon: const Icon(Icons.lock_outline_rounded, size: 16),
                        label: const Text('Unlock to resolve'),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ],
    ]);
  }
}
