import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../app.dart';
import '../../features/settings/settings_model.dart';
import '../../features/settings/settings_repository.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _urlController = TextEditingController();
  final _deviceController = TextEditingController(text: 'ESP32_001');
  bool _testing = false;
  bool _passed = false;
  String? _result;
  String? _urlError;
  String? _deviceError;

  @override
  void initState() {
    super.initState();
    _urlController.addListener(_resetPassed);
    _deviceController.addListener(_resetPassed);
  }

  void _resetPassed() {
    if (_passed) setState(() => _passed = false);
  }

  Future<void> _test() async {
    final urlErr = validateBaseUrl(_urlController.text);
    final devErr = validateDeviceId(_deviceController.text);
    setState(() {
      _urlError = urlErr;
      _deviceError = devErr;
      _result = null;
    });
    if (urlErr != null || devErr != null) return;
    setState(() => _testing = true);
    try {
      final client = ApiClient(baseUrl: _urlController.text.trim());
      final h = await client.health();
      client.dispose();
      if (!mounted) return;
      if (h.status == 'ok') {
        setState(() {
          _passed = true;
          _result = 'OK';
        });
      } else {
        setState(() {
          _passed = false;
          _result = 'Unexpected response';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _passed = false;
        _result = 'Connection failed: $e';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _continue() async {
    if (!_passed) return;
    final repo = ref.read(settingsRepositoryProvider);
    final settings = AppSettings(
      backendBaseUrl: _urlController.text.trim(),
      deviceId: _deviceController.text.trim(),
      cameraName: null,
      flipUploadedFrames: false,
    );
    await repo.save(settings);
    await repo.markSetupCompleted();
    ref.read(setupCompletedProvider.notifier).state = true;
    if (!mounted) return;
    context.go('/');
  }

  @override
  void dispose() {
    _urlController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showWarning = needsCleartextWarning(_urlController.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome - connect to your system')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: 'Backend URL',
                  hintText: 'http://192.168.1.50:8000',
                  errorText: _urlError,
                ),
              ),
              if (showWarning) ...[
                const SizedBox(height: 8),
                const Text('Plain HTTP to a non-local host: data is unencrypted.'),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _deviceController,
                decoration: InputDecoration(
                  labelText: 'Device ID',
                  errorText: _deviceError,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _testing ? null : _test,
                child: Text(_testing ? 'Testing...' : 'Test connection'),
              ),
              if (_result != null) ...[
                const SizedBox(height: 8),
                Text(_result!),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _passed ? _continue : null,
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
