import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app.dart';
import '../admin_api_client.dart';
import '../card_uid.dart';
import '../scan_card_controller.dart';

/// A dialog that lets an admin add a card to [userId] via scan or typed UID.
/// Returns `true` if a card was added.
class AddCardDialog extends ConsumerStatefulWidget {
  const AddCardDialog({required this.userId, super.key});
  final String userId;

  @override
  ConsumerState<AddCardDialog> createState() => _AddCardDialogState();
}

class _AddCardDialogState extends ConsumerState<AddCardDialog> {
  String _mode = 'scan'; // 'scan' or 'type'
  ScanCardController? _controller;
  final _uidController = TextEditingController();
  String? _error;
  String? _capturedUid;

  @override
  void dispose() {
    _controller?.dispose();
    _uidController.dispose();
    super.dispose();
  }

  void _enterScanMode() {
    _controller?.dispose();
    _controller = ScanCardController(
      loadDevices: () async {
        final page = await ref.read(adminClientProvider).listDevices();
        return page.items;
      },
      startCapture: (deviceId) =>
          ref.read(adminClientProvider).startCardCapture(deviceId),
      getCapture: (captureId) =>
          ref.read(adminClientProvider).getCardCapture(captureId),
      cancelCapture: (captureId) =>
          ref.read(adminClientProvider).cancelCardCapture(captureId),
    );
    _controller!.addListener((ScanCardState _) {
      if (mounted) setState(() {});
    });
    _controller!.start();
  }

  void _exitScanMode() {
    _controller?.dispose();
    _controller = null;
  }

  void _switchMode(String mode) {
    if (mode == _mode) return;
    if (_mode == 'scan') _exitScanMode();
    setState(() {
      _mode = mode;
      _error = null;
      _capturedUid = null;
    });
    if (mode == 'scan') _enterScanMode();
  }

  Future<void> _useCard() async {
    final uid = _capturedUid;
    if (uid == null) return;
    setState(() => _error = null);
    try {
      await ref.read(adminClientProvider).createCard(widget.userId, uid);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = adminErrorMessage(e));
    }
  }

  @override
  void initState() {
    super.initState();
    _enterScanMode();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return AlertDialog(
      title: const Text('Add card'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Mode toggle
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'scan', label: Text('Scan card')),
                  ButtonSegment(value: 'type', label: Text('Type UID')),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => _switchMode(s.first),
              ),
              const SizedBox(height: 16),
              if (_mode == 'scan') ..._buildScan(controller),
              if (_mode == 'type') ..._buildTyped(),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        if (_mode == 'type')
          FilledButton(
              onPressed: () async {
                final validationError = validateCardUid(_uidController.text);
                if (validationError != null) {
                  setState(() => _error = validationError);
                  return;
                }
                setState(() => _error = null);
                final navigator = Navigator.of(context);
                try {
                  await ref.read(adminClientProvider).createCard(
                        widget.userId,
                        normalizeCardUid(_uidController.text),
                      );
                  if (mounted) navigator.pop(true);
                } catch (e) {
                  if (mounted) setState(() => _error = adminErrorMessage(e));
                }
              },
            child: const Text('Add card'),
          ),
      ],
    );
  }

  List<Widget> _buildScan(ScanCardController? controller) {
    if (controller == null) return [const SizedBox.shrink()];

    final state = controller.currentState;

    if (state.phase == ScanCardPhase.pickingReader &&
        state.readers.isEmpty &&
        state.message == 'No reader is online') {
      return [
        const Text('No reader is online.', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => controller.start(),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ];
    }

    if (state.phase == ScanCardPhase.pickingReader &&
        state.readers.length > 1) {
      return [
        const Text('Select a reader to scan with:'),
        const SizedBox(height: 8),
        for (final r in state.readers)
          ListTile(
            title: Text(r.name),
            subtitle: Text(r.deviceId),
            onTap: () => controller.selectReader(r.deviceId),
          ),
      ];
    }

    if (state.phase == ScanCardPhase.starting) {
      return [
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 8),
        const Text('Starting capture…', textAlign: TextAlign.center),
      ];
    }

    if (state.phase == ScanCardPhase.waiting) {
      return [
        const Text('Tap the card on the reader now',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (state.secondsLeft != null)
          Text('${state.secondsLeft}s remaining',
              textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => controller.cancel(),
          child: const Text('Cancel'),
        ),
      ];
    }

    if (state.phase == ScanCardPhase.captured) {
      final uid = state.capture?.cardUid;
      final alreadyRegistered = state.capture?.alreadyRegistered ?? false;
      _capturedUid = uid;
      return [
        Text('Card captured: ${formatUidPairs(uid ?? '')}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'monospace')),
        const SizedBox(height: 8),
        if (alreadyRegistered)
          const Text('This card is already registered',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.red)),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton(
              onPressed: (uid != null && !alreadyRegistered) ? _useCard : null,
              child: const Text('Use this card'),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: () {
                setState(() {
                  _capturedUid = null;
                  _error = null;
                });
                controller.retry();
              },
              child: const Text('Scan again'),
            ),
          ],
        ),
      ];
    }

    if (state.phase == ScanCardPhase.expired) {
      return [
        const Text('Capture expired. Try again.',
            textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => controller.start(),
          child: const Text('Retry'),
        ),
      ];
    }

    if (state.phase == ScanCardPhase.cancelled) {
      return [
        const Text('Capture cancelled.', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => controller.start(),
          child: const Text('Retry'),
        ),
      ];
    }

    if (state.phase == ScanCardPhase.error) {
      return [
        Text(state.message ?? 'Error', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => controller.start(),
          child: const Text('Retry'),
        ),
      ];
    }

    return [const SizedBox.shrink()];
  }

  List<Widget> _buildTyped() {
    return [
      TextField(
        controller: _uidController,
        decoration: const InputDecoration(
          labelText: 'Card UID',
          helperText:
              '8, 14 or 20 hex characters. Spaces, colons and '
              'dashes are removed.',
          border: OutlineInputBorder(),
        ),
        textCapitalization: TextCapitalization.characters,
      ),
    ];
  }
}
