import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart';
import '../../core/api_client.dart';
import '../../core/platform_defaults.dart';
import '../camera/camera_service.dart';
import '../camera/frame_processor.dart';
import '../settings/settings_model.dart';

/// Developer tools: verify cameras and backend reachability without a
/// door session. Frames are processed exactly as uploads would be and
/// shown from memory only -- never saved or shared.
class DevToolsScreen extends ConsumerStatefulWidget {
  const DevToolsScreen({super.key});
  @override
  ConsumerState<DevToolsScreen> createState() => _DevToolsScreenState();
}

class _DevToolsScreenState extends ConsumerState<DevToolsScreen> {
  List<CameraInfo> _cameras = const [];
  AppSettings? _settings;
  Uint8List? _thumbnail;
  ProcessedFrameInfo? _info;
  bool _flipApplied = false;
  String? _status;
  String? _healthResult;
  late final CameraService _cameraService;

  @override
  void initState() {
    super.initState();
    _cameraService = ref.read(cameraServiceProvider);
    _load();
  }

  @override
  void dispose() {
    _thumbnail = null;
    // Guaranteed disposal on route pop (capture paths also dispose
    // in their finally blocks; the shared service is idempotent).
    unawaited(_cameraService.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await ref.read(settingsRepositoryProvider).load();
    ref.read(apiClientProvider).baseUrl = settings.backendBaseUrl;
    List<CameraInfo> cameras = const [];
    String? status;
    try {
      cameras = await ref.read(cameraServiceProvider).listCameras();
    } on CameraFailure catch (e) {
      status = e.message;
    }
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _cameras = cameras;
      _status = status;
    });
  }

  Future<void> _captureTestFrame() async {
    final camera = ref.read(cameraServiceProvider);
    final settings =
        await ref.read(settingsRepositoryProvider).load();
    setState(() => _status = 'Capturing...');
    try {
      await camera.initialize(settings.cameraName, owner: 'dev-tools');
      final raw = await camera.takePicture();
      final processed = await processFramesDefault(
        [raw],
        settings.flipUploadedFrames,
      );
      final frame = processed.first;
      final info = probeProcessedFrame(frame);
      if (!mounted) return;
      setState(() {
        _thumbnail = frame;
        _info = info;
        _flipApplied = settings.flipUploadedFrames;
        _status = null;
      });
    } on CameraFailure catch (e) {
      if (mounted) setState(() => _status = e.message);
    } catch (e) {
      if (mounted) setState(() => _status = 'Capture failed: $e');
    } finally {
      await camera.dispose();
    }
  }

  Future<void> _ping() async {
    final settings =
        await ref.read(settingsRepositoryProvider).load();
    final client = ApiClient(baseUrl: settings.backendBaseUrl);
    try {
      final health = await client.health();
      if (mounted) {
        setState(() => _healthResult = 'Connection OK (${health.status})');
      }
    } catch (e) {
      if (mounted) setState(() => _healthResult = 'Connection failed: $e');
    } finally {
      client.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Developer tools')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('App version: $appVersionLabel'),
          const SizedBox(height: 8),
          Text(
            settings == null
                ? 'Settings: loading...'
                : 'Effective settings: URL=${settings.backendBaseUrl}, '
                    'device=${settings.deviceId}, '
                    'camera=${settings.cameraName ?? 'default'}, '
                    'flip=${settings.flipUploadedFrames}',
          ),
          const Divider(height: 32),
          const Text('Cameras'),
          for (final c in _cameras)
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: Text(c.name),
              subtitle: Text(c.lensFacing.name),
            ),
          if (_cameras.isEmpty)
            const Text('No cameras detected.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _captureTestFrame,
            child: const Text('Capture test frame'),
          ),
          if (_status != null) ...[
            const SizedBox(height: 8),
            Text(_status!),
          ],
          if (_thumbnail != null && _info != null) ...[
            const SizedBox(height: 16),
            const Text('Processed test frame (memory only, not saved):'),
            const SizedBox(height: 8),
            Image.memory(
              _thumbnail!,
              key: const Key('dev-thumbnail'),
              width: 160,
            ),
            const SizedBox(height: 8),
            Text('Byte size: ${_info!.byteSize} bytes'),
            Text('Dimensions: ${_info!.width} x ${_info!.height}'),
            Text('JPEG valid: ${_info!.isJpeg ? 'yes' : 'no'}'),
            Text(
              'Processing: EXIF orientation baked, '
              '${_flipApplied ? 'horizontal flip applied' : 'no flip'}, '
              'width capped at ${FrameProcessing.maxWidth}px, '
              'JPEG quality ${FrameProcessing.jpegQuality}',
            ),
            const SizedBox(height: 12),
            const Text(
              'Hold printed text up to the camera. If it reads '
              'backwards here, the upload is mirrored; toggle the '
              'flip setting until it reads correctly.',
            ),
          ],
          const Divider(height: 32),
          OutlinedButton(
            onPressed: _ping,
            child: const Text('Ping backend (/health)'),
          ),
          if (_healthResult != null) ...[
            const SizedBox(height: 8),
            Text(_healthResult!, key: const Key('dev-health-result')),
          ],
        ],
      ),
    );
  }
}
