import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app.dart';
import '../../core/api_client.dart';
import '../camera/camera_service.dart';
import 'help_screen.dart';
import 'settings_model.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _urlController = TextEditingController();
  final _deviceController = TextEditingController();
  String? _cameraName;
  bool _flip = false;
  bool _showDevTools = false;
  List<CameraInfo> _cameras = const [];
  String? _urlError;
  String? _deviceError;
  String? _testResult;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _urlController.addListener(() => setState(() {}));
    _load();
  }

  Future<void> _load() async {
    final settings = await ref.read(settingsRepositoryProvider).load();
    List<CameraInfo> cameras = const [];
    try {
      cameras = await ref.read(cameraServiceProvider).listCameras();
    } on CameraFailure {
      cameras = const [];
    }
    final showDevTools =
        await ref.read(settingsRepositoryProvider).loadShowDevTools();
    if (!mounted) return;
    setState(() {
      _urlController.text = settings.backendBaseUrl;
      _deviceController.text = settings.deviceId;
      _cameraName = settings.cameraName;
      _flip = settings.flipUploadedFrames;
      _showDevTools = showDevTools;
      _cameras = cameras;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final urlError = validateBaseUrl(_urlController.text);
    final deviceError = validateDeviceId(_deviceController.text);
    setState(() {
      _urlError = urlError;
      _deviceError = deviceError;
    });
    if (urlError != null || deviceError != null) return;
    final settings = AppSettings(
      backendBaseUrl: _urlController.text.trim(),
      deviceId: _deviceController.text.trim(),
      cameraName: _cameraName,
      flipUploadedFrames: _flip,
    );
    await ref.read(settingsRepositoryProvider).save(settings);
    ref.read(apiClientProvider).baseUrl = settings.backendBaseUrl;
    ref.invalidate(appSettingsProvider);
    // Awaited: a saved camera change must fully release the old
    // controller before anything can initialize a new one.
    await ref.read(cameraServiceProvider).dispose();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
  }

  Future<void> _testConnection() async {
    final client = ApiClient(baseUrl: _urlController.text.trim());
    try {
      final health = await client.health();
      setState(() => _testResult = 'Connection OK (${health.status})');
    } catch (e) {
      setState(() => _testResult = 'Connection failed: $e');
    } finally {
      client.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final showWarning = needsCleartextWarning(_urlController.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (showWarning) ...[
                  MaterialBanner(
                    content: const Text(
                        'Warning: this URL uses plain HTTP to a non-local '
                        'host. Traffic is unencrypted; use HTTPS outside '
                        'a trusted local network.'),
                    actions: const [SizedBox.shrink()],
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _urlController,
                  decoration: InputDecoration(
                    labelText: 'Backend base URL',
                    errorText: _urlError,
                    border: const OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _deviceController,
                  decoration: InputDecoration(
                    labelText: 'Device ID',
                    errorText: _deviceError,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: _cameraName,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Camera',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Default (front if available)'),
                    ),
                    for (final c in _cameras)
                      DropdownMenuItem<String?>(
                        value: c.name,
                        child: Text('${c.name} (${c.lensFacing.name})'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _cameraName = v),
                ),
                if (_cameras.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('No cameras detected on this device.'),
                  ),
                const SizedBox(height: 16),
                SwitchListTile(
                  title: const Text('Flip uploaded frames horizontally'),
                  subtitle: const Text(
                      'Turn this on only if you turn your head correctly '
                      'but verification keeps failing with a liveness error.'),
                  value: _flip,
                  onChanged: (v) => setState(() => _flip = v),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _testConnection,
                  child: const Text('Test connection'),
                ),
                if (_testResult != null) ...[
                  const SizedBox(height: 8),
                  Text(_testResult!, key: const Key('test-result')),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _save,
                  child: const Text('Save'),
                ),
                const SizedBox(height: 24),
                ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: const Text('Help & Instructions'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const HelpScreen()),
                  ),
                ),
                const SizedBox(height: 24),
                const Text('Advanced',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                SwitchListTile(
                  title: const Text('Show developer tools'),
                  subtitle: const Text(
                      'Needed to check the camera and the '
                      '\'flip uploaded frames\' setting on a new device.'),
                  value: _showDevTools,
                  onChanged: (v) async {
                    setState(() => _showDevTools = v);
                    await ref
                        .read(settingsRepositoryProvider)
                        .saveShowDevTools(v);
                  },
                ),
                if (_showDevTools)
                  ListTile(
                    leading: const Icon(Icons.developer_mode),
                    title: const Text('Developer tools'),
                    onTap: () => context.push('/dev-tools'),
                  ),
              ],
            ),
    );
  }
}
