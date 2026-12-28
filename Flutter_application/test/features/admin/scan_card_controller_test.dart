import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/scan_card_controller.dart';

DeviceInfo _device({
  String deviceId = 'ESP32_001',
  String name = 'Door lock',
  String status = 'active',
  bool online = true,
}) =>
    DeviceInfo(
      deviceId: deviceId,
      name: name,
      status: status,
      online: online,
      lastSeen: null,
      lastRelayState: null,
      lastIp: null,
    );

CardCapture _capture({
  String captureId = 'CAP_1',
  String status = 'WAITING',
  int secondsLeft = 30,
  String? cardUid,
  bool alreadyRegistered = false,
}) =>
    CardCapture(
      captureId: captureId,
      status: status,
      secondsLeft: secondsLeft,
      cardUid: cardUid,
      alreadyRegistered: alreadyRegistered,
    );

/// A delay fake where each call returns a new Completer that the test
/// controls by calling [tick].
class _Delay {
  _Delay();
  int calls = 0;
  Completer<void>? _current;

  Future<void> call(Duration duration) {
    calls++;
    _current = Completer<void>();
    return _current!.future;
  }

  void tick() {
    _current?.complete();
    _current = null;
  }
}

void main() {
  group('ScanCardController', () {
    late List<DeviceInfo> devices;
    late List<String> startedDevices;
    late List<String> cancelledIds;
    late Map<String, CardCapture> captures;
    late _Delay delay;

    void resetFakes({
      List<DeviceInfo>? devs,
      Map<String, CardCapture>? caps,
    }) {
      devices = devs ?? [_device()];
      startedDevices = [];
      cancelledIds = [];
      captures = caps ?? {};
      delay = _Delay();
    }

    ScanCardController buildController() {
      return ScanCardController(
        loadDevices: () async => devices,
        startCapture: (deviceId) async {
          startedDevices.add(deviceId);
          final cap = captures[deviceId];
          if (cap == null) {
            throw const HttpFailure(404, 'Capture not found');
          }
          return cap;
        },
        getCapture: (captureId) async {
          final cap = captures.values.firstWhere(
            (c) => c.captureId == captureId,
            orElse: () => throw const HttpFailure(404, 'Capture not found'),
          );
          return cap;
        },
        cancelCapture: (captureId) async {
          cancelledIds.add(captureId);
        },
        delay: delay.call,
      );
    }

    // ---- happy path ----

    test('happy path: picks sole reader, starts, polls, captures', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'CAPTURED', secondsLeft: 0,
            cardUid: 'A1B2C3D4', alreadyRegistered: false)},
      );
      final controller = buildController();
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.waiting);
      expect(startedDevices, ['ESP32_001']);
      expect(controller.state.readers, hasLength(1));
      expect(controller.state.selectedReader?.deviceId, 'ESP32_001');
      expect(controller.state.capture?.status, 'CAPTURED');

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.captured);
      expect(controller.state.capture?.cardUid, 'A1B2C3D4');
      expect(controller.state.capture?.alreadyRegistered, isFalse);
      expect(controller.state.error, isNull);
      controller.dispose();
    });

    // ---- expired ----

    test('expired: polling transitions to expired', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'EXPIRED', secondsLeft: 0)},
      );
      final controller = buildController();
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.waiting);

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.expired);
      expect(controller.state.error, isNull);
      controller.dispose();
    });

    // ---- cancelled ----

    test('cancelled: polling transitions to cancelled', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'CANCELLED', secondsLeft: 0)},
      );
      final controller = buildController();
      await controller.start();

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.cancelled);
      controller.dispose();
    });

    // ---- already registered ----

    test('already registered: captured card with alreadyRegistered=true',
        () async {
      resetFakes(
        caps: {'ESP32_001': _capture(
          status: 'CAPTURED',
          secondsLeft: 0,
          cardUid: 'DEADBEEF',
          alreadyRegistered: true,
        )},
      );
      final controller = buildController();
      await controller.start();

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.captured);
      expect(controller.state.capture?.cardUid, 'DEADBEEF');
      expect(controller.state.capture?.alreadyRegistered, isTrue);
      controller.dispose();
    });

    // ---- device offline ----

    test('device offline: startCapture 409 DEVICE_OFFLINE -> error',
        () async {
      resetFakes();
      final controller = ScanCardController(
        loadDevices: () async => devices,
        startCapture: (deviceId) async {
          throw const HttpFailure(409, 'DEVICE_OFFLINE');
        },
        getCapture: (captureId) async => throw const HttpFailure(404, 'x'),
        cancelCapture: (captureId) async {},
        delay: delay.call,
      );
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.error);
      expect(controller.state.error, 'DEVICE_OFFLINE');
      controller.dispose();
    });

    // ---- no online reader ----

    test('no online reader: shows No reader is online', () async {
      resetFakes(devs: [
        _device(online: false),
        _device(status: 'disabled', online: true),
      ]);
      final controller = buildController();
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.pickingReader);
      expect(controller.state.readers, isEmpty);
      expect(controller.state.message, 'No reader is online');
      controller.dispose();
    });

    // ---- network error mid-poll ----

    test('network error mid-poll: error state, polling stops', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'WAITING', secondsLeft: 30)},
      );
      var getCall = 0;
      final controller = ScanCardController(
        loadDevices: () async => devices,
        startCapture: (deviceId) async =>
            _capture(status: 'WAITING', secondsLeft: 30),
        getCapture: (captureId) async {
          getCall++;
          if (getCall == 1) {
            throw const HttpFailure(503, 'FACE_ENGINE_UNAVAILABLE');
          }
          return _capture(status: 'CAPTURED', secondsLeft: 0);
        },
        cancelCapture: (captureId) async {},
        delay: delay.call,
      );
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.waiting);

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.error);
      expect(getCall, 1);
      controller.dispose();
    });

    // ---- polling stops on terminal state ----

    test('polling stops on captured: no further polls', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'CAPTURED', secondsLeft: 0,
            cardUid: 'A1B2C3D4')},
      );
      var getCall = 0;
      final controller = ScanCardController(
        loadDevices: () async => devices,
        startCapture: (deviceId) async => _capture(status: 'CAPTURED',
            secondsLeft: 0, cardUid: 'A1B2C3D4'),
        getCapture: (captureId) async {
          getCall++;
          return _capture(status: 'CAPTURED', secondsLeft: 0,
              cardUid: 'A1B2C3D4');
        },
        cancelCapture: (captureId) async {},
        delay: delay.call,
      );
      await controller.start();

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.captured);
      expect(getCall, 1);
      controller.dispose();
    });

    // ---- cancel on close ----

    test('cancel on close: cancelCapture called when disposed while waiting',
        () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'WAITING', secondsLeft: 30)},
      );
      final controller = buildController();
      await controller.start();

      expect(controller.state.phase, ScanCardPhase.waiting);
      expect(cancelledIds, isEmpty);

      controller.dispose();

      expect(cancelledIds, ['CAP_1']);
    });

    // ---- countdown re-sync ----

    test('countdown re-synced from server seconds_left on each poll',
        () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'CAPTURED', secondsLeft: 25,
            cardUid: 'A1B2C3D4')},
      );
      var startSeconds = 30;
      final controller = ScanCardController(
        loadDevices: () async => devices,
        startCapture: (deviceId) async {
          startedDevices.add(deviceId);
          return _capture(status: 'WAITING', secondsLeft: startSeconds);
        },
        getCapture: (captureId) async {
          return _capture(status: 'CAPTURED', secondsLeft: 25,
              cardUid: 'A1B2C3D4');
        },
        cancelCapture: (captureId) async {
          cancelledIds.add(captureId);
        },
        delay: delay.call,
      );
      await controller.start();

      expect(controller.state.secondsLeft, startSeconds);

      delay.tick();
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, ScanCardPhase.captured);
      expect(controller.state.capture?.secondsLeft, 25);
      expect(delay.calls, 1);
      controller.dispose();
    });

    // ---- retry ----

    test('retry: resets state and reloads devices', () async {
      resetFakes(
        caps: {'ESP32_001': _capture(status: 'CAPTURED', secondsLeft: 0,
            cardUid: 'A1B2C3D4')},
      );
      final controller = buildController();
      await controller.start();

      delay.tick();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.phase, ScanCardPhase.captured);

      // Empty devices -> no reader -> stays at pickingReader
      resetFakes(devs: [], caps: {});
      await controller.retry();

      expect(controller.state.phase, ScanCardPhase.pickingReader);
      expect(controller.state.capture, isNull);
      expect(controller.state.secondsLeft, isNull);
      expect(controller.state.error, isNull);
      expect(controller.state.message, 'No reader is online');
      controller.dispose();
    });
  });
}
