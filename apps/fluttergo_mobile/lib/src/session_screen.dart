import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'session_controller.dart';

class SessionScreen extends ConsumerStatefulWidget {
  const SessionScreen({super.key});

  @override
  ConsumerState<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends ConsumerState<SessionScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionControllerProvider);
    final connected =
        state.status != ConnectionStatus.idle &&
        state.status != ConnectionStatus.failed;
    if (!connected) return const _HomeScreen();

    final screens = [
      const _PreviewScreen(),
      const _LogsScreen(),
      const _SettingsScreen(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(state.manifest?.projectName ?? 'Connecting'),
        actions: [
          _StatusPill(status: state.status),
          const SizedBox(width: 12),
        ],
      ),
      body: IndexedStack(index: _tab, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.phone_android),
            label: 'Preview',
          ),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Logs'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}

class _HomeScreen extends ConsumerWidget {
  const _HomeScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionControllerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('FlutterGo')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 40),
          const Icon(Icons.bolt, size: 72, color: Color(0xFF8D98FF)),
          const SizedBox(height: 20),
          Text(
            'Run Flutter anywhere nearby.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 12),
          Text(
            'Start fluttergo on your computer, then scan its QR code.',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(color: Colors.white70),
          ),
          const SizedBox(height: 36),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const _ScannerScreen()),
            ),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan project QR'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _showManualConnect(context, ref),
            icon: const Icon(Icons.keyboard),
            label: const Text('Paste connection payload'),
          ),
          if (state.status == ConnectionStatus.connecting) ...[
            const SizedBox(height: 24),
            const LinearProgressIndicator(),
          ],
          if (state.error != null) ...[
            const SizedBox(height: 24),
            Text(
              state.error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showManualConnect(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final payload = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connection payload'),
        content: TextField(
          controller: controller,
          minLines: 3,
          maxLines: 6,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '{"server":"192.168.1.2", ...}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (payload != null && payload.trim().isNotEmpty) {
      await ref.read(sessionControllerProvider.notifier).connect(payload);
    }
  }
}

class _ScannerScreen extends ConsumerStatefulWidget {
  const _ScannerScreen();

  @override
  ConsumerState<_ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<_ScannerScreen> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan FlutterGo QR')),
      body: MobileScanner(
        onDetect: (capture) async {
          if (_handled) return;
          final payload = capture.barcodes
              .map((barcode) => barcode.rawValue)
              .whereType<String>()
              .firstOrNull;
          if (payload == null) return;
          _handled = true;
          Navigator.of(context).pop();
          await ref.read(sessionControllerProvider.notifier).connect(payload);
        },
      ),
    );
  }
}

class _PreviewScreen extends ConsumerWidget {
  const _PreviewScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionControllerProvider);
    return Stack(
      children: [
        const Positioned.fill(child: FlutterGoRuntimeView()),
        if (state.runtimeRevision < 0)
          Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state.runtimeLoading)
                      const CircularProgressIndicator()
                    else
                      const Icon(Icons.sync, size: 40),
                    const SizedBox(height: 16),
                    Text(
                      state.runtimeLoading
                          ? 'Downloading runtime'
                          : 'Waiting for the first runtime build',
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Reload signal ${state.reloadRevision}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (state.runtimeLoading && state.runtimeRevision >= 0)
          const Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: LinearProgressIndicator(),
          ),
        if (state.error != null && state.runtimeRevision >= 0)
          Positioned(
            left: 16,
            right: 16,
            top: 16,
            child: Card(
              color: const Color(0xFF5A1A22),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.white),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        state.error!,
                        maxLines: 5,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      onPressed: () => ref
                          .read(sessionControllerProvider.notifier)
                          .clearError(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Chip(
            avatar: const Icon(Icons.memory, size: 18),
            label: Text(
              state.runtimeRevision >= 0
                  ? 'Runtime ${state.runtimeRevision}'
                        '${state.reloadMode == ReloadMode.hotReload ? ' - hot reload' : ''}'
                        '${state.lastReloadMilliseconds == null ? '' : ' - ${state.lastReloadMilliseconds}ms'}'
                  : 'Fake reload ${state.reloadRevision}',
            ),
          ),
        ),
      ],
    );
  }
}

class _LogsScreen extends ConsumerWidget {
  const _LogsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logs = ref.watch(sessionControllerProvider).logs.reversed.toList();
    return Scaffold(
      body: logs.isEmpty
          ? const Center(child: Text('No logs yet.'))
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: logs.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final log = logs[index];
                return ListTile(
                  dense: true,
                  leading: Icon(
                    log.level == 'error'
                        ? Icons.error_outline
                        : log.level == 'warning'
                        ? Icons.warning_amber
                        : Icons.chevron_right,
                    color: log.level == 'error'
                        ? Colors.redAccent
                        : log.level == 'warning'
                        ? Colors.amber
                        : Colors.blueAccent,
                  ),
                  title: Text(
                    log.message,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  subtitle: Text(log.timestamp.toIso8601String()),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.small(
        onPressed: () =>
            ref.read(sessionControllerProvider.notifier).clearLogs(),
        child: const Icon(Icons.delete_outline),
      ),
    );
  }
}

class _SettingsScreen extends ConsumerWidget {
  const _SettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionControllerProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          title: const Text('Server'),
          subtitle: Text(state.manifest?.httpUrl ?? 'Unknown'),
        ),
        ListTile(
          title: const Text('Flutter SDK'),
          subtitle: Text(state.manifest?.sdkVersion ?? 'Unknown'),
        ),
        ListTile(
          title: const Text('Engine revision'),
          subtitle: Text(state.manifest?.engineRevision ?? 'Unknown'),
        ),
        const SizedBox(height: 24),
        FilledButton.tonalIcon(
          onPressed: () =>
              ref.read(sessionControllerProvider.notifier).disconnect(),
          icon: const Icon(Icons.link_off),
          label: const Text('Disconnect'),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final ConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    final connected = status == ConnectionStatus.connected;
    return Chip(
      avatar: Icon(
        connected ? Icons.circle : Icons.sync,
        size: 12,
        color: connected ? Colors.greenAccent : Colors.amber,
      ),
      label: Text(connected ? 'Connected' : 'Reconnecting'),
    );
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
