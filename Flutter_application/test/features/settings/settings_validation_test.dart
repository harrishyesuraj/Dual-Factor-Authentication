import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/settings/settings_model.dart';

void main() {
  group('validateBaseUrl', () {
    test('accepts http/https with host', () {
      expect(validateBaseUrl('http://127.0.0.1:8000'), isNull);
      expect(validateBaseUrl('http://10.0.2.2:8000'), isNull);
      expect(validateBaseUrl('https://example.com:8443'), isNull);
      expect(validateBaseUrl('  http://192.168.1.10:8000  '), isNull);
    });

    test('rejects empty, wrong scheme, missing host', () {
      expect(validateBaseUrl(''), isNotNull);
      expect(validateBaseUrl('ftp://example.com'), isNotNull);
      expect(validateBaseUrl('http://'), isNotNull);
      expect(validateBaseUrl('example.com:8000'), isNotNull);
    });
  });

  group('needsCleartextWarning', () {
    test('warns on plain http to non-local hosts only', () {
      expect(needsCleartextWarning('http://example.com:8000'), isTrue);
      expect(needsCleartextWarning('http://192.168.1.10:8000'), isTrue);
      expect(needsCleartextWarning('http://127.0.0.1:8000'), isFalse);
      expect(needsCleartextWarning('http://localhost:8000'), isFalse);
      expect(needsCleartextWarning('http://10.0.2.2:8000'), isFalse);
      expect(needsCleartextWarning('https://example.com'), isFalse);
    });
  });

  group('validateDeviceId', () {
    test('accepts backend pattern ids', () {
      expect(validateDeviceId('ESP32_001'), isNull);
      expect(validateDeviceId('door-1'), isNull);
      expect(validateDeviceId('A' * 32), isNull);
    });

    test('rejects empty, spaces, too long, bad chars', () {
      expect(validateDeviceId(''), isNotNull);
      expect(validateDeviceId('   '), isNotNull);
      expect(validateDeviceId('ESP 32'), isNotNull);
      expect(validateDeviceId('A' * 33), isNotNull);
      expect(validateDeviceId('ESP.32'), isNotNull);
    });
  });
}
