import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/failures.dart';
import 'admin_api_client.dart';
import 'admin_models.dart';

enum ScanCardPhase {
  pickingReader,
  starting,
  waiting,
  captured,
  expired,
  cancelled,
  error,
}

class ScanCardState {
  const ScanCardState({
    this.phase = ScanCardPhase.pickingReader,
    this.readers = const <DeviceInfo>[],
    this.selectedReader,
    this.capture,
    this.secondsLeft,
    this.message,
    this.error,
  });

  final ScanCardPhase phase;
  final List<DeviceInfo> readers;
  final DeviceInfo? selectedReader;
  final CardCapture? capture;
  final int? secondsLeft;
  final String? message;
  final String? error;

  bool get isTerminal =>
      phase == ScanCardPhase.captured ||
      phase == ScanCardPhase.expired ||
      phase == ScanCardPhase.cancelled ||
      phase == ScanCardPhase.error;

  bool get isBusy =>
      phase == ScanCardPhase.starting || phase == ScanCardPhase.waiting;

  ScanCardState copyWith({
    ScanCardPhase? phase,
    List<DeviceInfo>? readers,
    DeviceInfo? selectedReader,
    bool clearSelectedReader = false,
    CardCapture? capture,
    bool clearCapture = false,
    int? secondsLeft,
    bool clearSecondsLeft = false,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) =>
      ScanCardState(
        phase: phase ?? this.phase,
        readers: readers ?? this.readers,
        selectedReader: clearSelectedReader
            ? null
            : (selectedReader ?? this.selectedReader),
        capture: clearCapture ? null : (capture ?? this.capture),
        secondsLeft: clearSecondsLeft
            ? null
            : (secondsLeft ?? this.secondsLeft),
        message: clearMessage ? null : (message ?? this.message),
        error: clearError ? null : (error ?? this.error),
      );
}

typedef StartCapture = Future<CardCapture> Function(String deviceId);
typedef GetCapture = Future<CardCapture> Function(String captureId);
typedef CancelCapture = Future<void> Function(String captureId);
typedef ScanDelay = Future<void> Function(Duration duration);

/// Drives the scan-to-add card capture flow: pick an online+active reader,
/// start a capture, poll for completion, surface the card UID only in state
/// (never in messages). Fakes for API and delay allow synchronous tests.
class ScanCardController extends StateNotifier<ScanCardState> {
  ScanCardController({
    required this.startCapture,
    required this.getCapture,
    required this.cancelCapture,
    required this.loadDevices,
    ScanDelay? delay,
  })  : _delay = delay ?? Future<void>.delayed,
        super(const ScanCardState());

  final StartCapture startCapture;
  final GetCapture getCapture;
  final CancelCapture cancelCapture;
  final Future<List<DeviceInfo>> Function() loadDevices;
  final ScanDelay _delay;

  int _generation = 0;
  String? _captureId;

  bool _isCurrent(int generation) => mounted && generation == _generation;

  ScanCardState get currentState => state;

  DeviceInfo? _firstOrNull(List<DeviceInfo> list, bool Function(DeviceInfo) test) {
    for (final item in list) {
      if (test(item)) return item;
    }
    return null;
  }

  /// (Re)loads devices, filters to online+active readers, auto-starts when
  /// exactly one, shows "No reader is online" when none.
  Future<void> start() async {
    final generation = ++_generation;
    _captureId = null;

    List<DeviceInfo> devices;
    try {
      devices = await loadDevices();
      if (!_isCurrent(generation)) return;
    } on HttpFailure catch (e) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.error,
        error: e.code,
        message: adminErrorMessage(e),
        clearCapture: true,
        clearSecondsLeft: true,
      );
      return;
    } on Failure catch (e) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.error,
        error: e.toString(),
        message: adminErrorMessage(e),
        clearCapture: true,
        clearSecondsLeft: true,
      );
      return;
    }

    final readers = devices.where((d) => d.online && d.isActive).toList();
    if (!_isCurrent(generation)) return;

    state = state.copyWith(
      phase: ScanCardPhase.pickingReader,
      readers: readers,
      clearSelectedReader: true,
      clearCapture: true,
      clearSecondsLeft: true,
      clearError: true,
      clearMessage: true,
    );

    if (readers.isEmpty) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(message: 'No reader is online');
      return;
    }

    if (readers.length == 1) {
      await _startCapture(generation, readers.single.deviceId);
    }
  }

  /// User-selected reader (multi-reader case). Starts capture immediately.
  void selectReader(String deviceId) {
    final reader = _firstOrNull(
        state.readers, (d) => d.deviceId == deviceId);
    if (reader == null) return;
    state = state.copyWith(
      phase: ScanCardPhase.pickingReader,
      selectedReader: reader,
      clearMessage: true,
      clearError: true,
    );
    unawaited(_startCapture(++_generation, deviceId));
  }

  Future<void> _startCapture(int generation, String deviceId) async {
    state = state.copyWith(
      phase: ScanCardPhase.starting,
      selectedReader: _firstOrNull(
          state.readers, (d) => d.deviceId == deviceId),
      clearCapture: true,
      clearSecondsLeft: true,
    );

    CardCapture capture;
    try {
      capture = await startCapture(deviceId);
      if (!_isCurrent(generation)) return;
    } on HttpFailure catch (e) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.error,
        error: e.code,
        message: adminErrorMessage(e),
      );
      return;
    } on Failure catch (e) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.error,
        error: e.toString(),
        message: adminErrorMessage(e),
      );
      return;
    }

    _captureId = capture.captureId;
    state = state.copyWith(
      phase: ScanCardPhase.waiting,
      capture: capture,
      secondsLeft: capture.secondsLeft,
    );
    unawaited(_pollLoop(generation));
  }

  Future<void> _pollLoop(int generation) async {
    while (_isCurrent(generation)) {
      await _delay(const Duration(seconds: 1));
      if (!_isCurrent(generation)) return;
      if (_captureId == null) return;

      CardCapture updated;
      try {
        updated = await getCapture(_captureId!);
        if (!_isCurrent(generation)) return;
      } on HttpFailure catch (e) {
        if (!_isCurrent(generation)) return;
        state = state.copyWith(
          phase: ScanCardPhase.error,
          error: e.code,
          message: adminErrorMessage(e),
        );
        return;
      } on Failure catch (e) {
        if (!_isCurrent(generation)) return;
        state = state.copyWith(
          phase: ScanCardPhase.error,
          error: e.toString(),
          message: adminErrorMessage(e),
        );
        return;
      }

      state = state.copyWith(
        capture: updated,
        secondsLeft: updated.secondsLeft,
      );

      switch (updated.status) {
        case 'CAPTURED':
          if (!_isCurrent(generation)) return;
          state = state.copyWith(
            phase: ScanCardPhase.captured,
            clearSecondsLeft: true,
          );
          return;
        case 'EXPIRED':
          if (!_isCurrent(generation)) return;
          state = state.copyWith(
            phase: ScanCardPhase.expired,
            clearSecondsLeft: true,
          );
          return;
        case 'CANCELLED':
          if (!_isCurrent(generation)) return;
          state = state.copyWith(
            phase: ScanCardPhase.cancelled,
            clearSecondsLeft: true,
          );
          return;
        case 'WAITING':
          if (updated.secondsLeft <= 0) {
            if (!_isCurrent(generation)) return;
            state = state.copyWith(
              phase: ScanCardPhase.expired,
              clearSecondsLeft: true,
            );
            return;
          }
          break;
      }
    }
  }

  /// Cancels the in-flight capture (best effort) and returns to picking.
  Future<void> cancel() async {
    final cid = _captureId;
    _captureId = null;
    if (cid != null) {
      try {
        await cancelCapture(cid);
      } catch (_) {
        // best effort
      }
    }
    if (!mounted) return;
    state = state.copyWith(
      phase: ScanCardPhase.pickingReader,
      clearCapture: true,
      clearSecondsLeft: true,
      clearError: true,
      clearMessage: true,
    );
  }

  /// Retries from scratch: reloads devices and re-picks.
  Future<void> retry() async {
    _captureId = null;
    final generation = ++_generation;
    if (!mounted) return;
    state = const ScanCardState();
    unawaited(_reloadDevices(generation));
  }

  Future<void> _reloadDevices(int generation) async {
    try {
      final devices = await loadDevices();
      if (!_isCurrent(generation)) return;
      final readers = devices.where((d) => d.online && d.isActive).toList();
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.pickingReader,
        readers: readers,
        clearSelectedReader: true,
        clearCapture: true,
        clearSecondsLeft: true,
        clearError: true,
        clearMessage: true,
      );
      if (readers.isEmpty) {
        state = state.copyWith(message: 'No reader is online');
      } else if (readers.length == 1) {
        await _startCapture(generation, readers.single.deviceId);
      }
    } on Failure catch (e) {
      if (!_isCurrent(generation)) return;
      state = state.copyWith(
        phase: ScanCardPhase.error,
        error: e.toString(),
        message: adminErrorMessage(e),
      );
    }
  }

  @override
  void dispose() {
    final cid = _captureId;
    _captureId = null;
    if (cid != null) {
      unawaited(cancelCapture(cid));
    }
    super.dispose();
  }
}
