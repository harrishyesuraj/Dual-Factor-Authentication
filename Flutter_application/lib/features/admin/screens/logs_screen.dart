import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart';
import '../admin_api_client.dart';
import '../admin_models.dart';
import '../admin_providers.dart';
import '../admin_widgets.dart';

const logsPageSize = 50;

/// Presentation for a log `result` value. Known values get a distinct
/// icon/color; any unknown/future value renders generically (neutral
/// icon, default color) with its raw text shown in the tile title.
({IconData icon, Color? color}) logResultPresentation(String result) =>
    switch (result) {
      'GRANTED' => (icon: Icons.check_circle, color: Colors.green),
      'FACE_VERIFIED' => (icon: Icons.face, color: Colors.blue),
      'DENIED' => (icon: Icons.cancel, color: Colors.red),
      'SECURITY_EVENT' =>
        (icon: Icons.warning_amber, color: Colors.orange),
      _ => (icon: Icons.help_outline, color: null),
    };

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});
  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  String? _userId;
  String? _deviceId;
  String? _result;
  int _page = 0;

  int get _offset => _page * logsPageSize;

  void _resetPage() => setState(() => _page = 0);

  void _showDetail(AccessLogEntry entry) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text('Log #${entry.id}',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
              const SizedBox(height: 12),
              _row('Time', entry.timestamp),
              _row('Result', entry.result),
              _row('Reason', entry.reason),
              _row('User', entry.userId),
              _row('Device', entry.deviceId),
              _row('Session', entry.sessionId),
              _row('Card UID', entry.cardUid),
              _row('Face result', entry.faceResult),
              _row('RFID result', entry.rfidResult),
              _row('Source IP', entry.sourceIp),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _row(String label, String? value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text('$label: ${value ?? '—'}',
            maxLines: 2, overflow: TextOverflow.ellipsis),
      );

  @override
  Widget build(BuildContext context) {
    ref.watch(adminEpochProvider);
    final usersAsync = ref.watch(adminUsersProvider);
    final devicesAsync = ref.watch(adminDevicesProvider);
    final logsAsync = ref.watch(adminLogsProvider(LogsQuery(
      userId: _userId,
      deviceId: _deviceId,
      result: _result,
      limit: logsPageSize,
      offset: _offset,
    )));

    final users = usersAsync.valueOrNull ?? const <AdminUser>[];
    final devices = devicesAsync.valueOrNull?.items ?? const <DeviceInfo>[];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.of(context).size.height - 48,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String?>(
                    initialValue: _userId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'User',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All users'),
                      ),
                      for (final u in users)
                        DropdownMenuItem<String?>(
                          value: u.userId,
                          child: Text('${u.name} (${u.employeeId})'),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _userId = v);
                      _resetPage();
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _deviceId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Device',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All devices'),
                      ),
                      for (final d in devices)
                        DropdownMenuItem<String?>(
                          value: d.deviceId,
                          child: Text('${d.name} (${d.deviceId})'),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _deviceId = v);
                      _resetPage();
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _result,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Result',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All results'),
                      ),
                      DropdownMenuItem(value: 'GRANTED', child: Text('GRANTED')),
                      DropdownMenuItem(value: 'DENIED', child: Text('DENIED')),
                      DropdownMenuItem(
                        value: 'FACE_VERIFIED',
                        child: Text('FACE_VERIFIED'),
                      ),
                      DropdownMenuItem(
                        value: 'SECURITY_EVENT',
                        child: Text('SECURITY_EVENT')),
                    ],
                    onChanged: (v) {
                      setState(() => _result = v);
                      _resetPage();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              logsAsync.when(
                loading: () => const AdminLoadingView(),
                error: (e, _) => AdminErrorView(
                  error: e,
                  onRetry: () => ref.invalidate(adminLogsProvider),
                ),
                data: (page) {
                  if (page.items.isEmpty) {
                    return const AdminEmptyView('No log entries match.');
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: page.items.length,
                    itemBuilder: (context, i) {
                      final e = page.items[i];
                      final presentation = logResultPresentation(e.result);
                      return ListTile(
                        leading: Icon(
                          presentation.icon,
                          color: presentation.color,
                        ),
                        title: Text(
                          '${e.result}${e.reason != null ? ' — ${e.reason}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            if (e.timestamp != null) e.timestamp!,
                            if (e.userId != null) e.userId!,
                            if (e.deviceId != null) e.deviceId!,
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showDetail(e),
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: _page > 0
                        ? () => setState(() => _page--)
                        : null,
                    child: const Text('Previous'),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 200),
                    child: Text(
                      logsAsync.when(
                        data: (p) =>
                            'Page ${_page + 1} • ${p.total} entries (showing ${p.offset + 1}–${p.offset + p.items.length})',
                        loading: () => 'Loading…',
                        error: (e, _) => adminErrorMessage(e),
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final page = logsAsync.valueOrNull;
                      if (page != null && _offset + logsPageSize < page.total) {
                        setState(() => _page++);
                      }
                    },
                    child: const Text('Next'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
