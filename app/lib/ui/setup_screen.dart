/// First launch: fetch the setup data from the server and pick which device
/// this is. This step needs a connection.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late final _url = TextEditingController(text: AppScope.read(context).client.url);
  Setup? _setup;
  String? _error;
  bool _loading = false;

  Future<void> _connect() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await AppScope.read(context).connect(_url.text.trim());
      setState(() => _setup = s);
    } catch (e) {
      setState(() => _error =
          'Could not reach the server. Check the address and that the server is running.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Icon(Icons.inventory_2_rounded, size: 56, color: t.colorScheme.primary),
                const SizedBox(height: 16),
                Text('Lab Equipment', style: t.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                const SizedBox(height: 6),
                Text('To set up this device, connect to the server once. After that it works without a connection too.',
                    style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    textAlign: TextAlign.center),
                const SizedBox(height: 28),
                TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                      labelText: 'Server address', prefixIcon: Icon(Icons.dns_rounded)),
                  onSubmitted: (_) => _connect(),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _loading ? null : _connect,
                  icon: _loading
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.link_rounded),
                  label: const Text('Connect'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: t.colorScheme.error), textAlign: TextAlign.center),
                ],
                if (_setup != null) ...[
                  const SizedBox(height: 28),
                  Text('Which device is this?', style: t.textTheme.titleMedium),
                  const SizedBox(height: 10),
                  for (final d in _setup!.devices)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          leading: CircleAvatar(child: Text(d.id)),
                          title: Text(d.name),
                          subtitle: Text('Device number ${d.number}'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => AppScope.read(context)
                              .finishSetup(_url.text.trim(), _setup!, d.id),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
