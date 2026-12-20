import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/models/connection_alert.dart';

void main() {
  final now = DateTime.utc(2026, 9, 17, 12);
  test('unconfigured hardware does not raise a false disconnect alarm', () {
    final items = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {},
      firebase: {},
      now: now,
    );
    expect(items.where((item) => item.requiresAttention), isEmpty);
    expect(
      items.firstWhere((item) => item.component == 'ESP32').state,
      ConnectionStateKind.notConfigured,
    );
  });
  test('explicit fresh disconnected hardware raises an alert', () {
    final items = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {'readings_at': now.toIso8601String(), 'esp32_online': false},
      firebase: {},
      now: now,
    );
    expect(
      items.firstWhere((item) => item.component == 'ESP32').state,
      ConnectionStateKind.disconnected,
    );
  });
  test('old heartbeat is stale rather than healthy', () {
    final items = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {
        'readings_at': now
            .subtract(const Duration(minutes: 6))
            .toIso8601String(),
        'camera_online': true,
      },
      firebase: {},
      now: now,
    );
    expect(
      items.firstWhere((item) => item.component == 'Camera').state,
      ConnectionStateKind.stale,
    );
  });
  test(
    'Pi loss does not pretend downstream hardware was confirmed disconnected',
    () {
      final items = connectionHealth(
        checked: true,
        piOnline: false,
        telemetry: {'readings_at': now.toIso8601String(), 'esp32_online': true},
        firebase: {},
        now: now,
      );
      expect(items.first.state, ConnectionStateKind.disconnected);
      expect(
        items.firstWhere((item) => item.component == 'ESP32').state,
        ConnectionStateKind.unknown,
      );
    },
  );
  test('DHT11 reports notConfigured, online, stale, and disconnected accurately', () {
    final missing = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {'readings_at': now.toIso8601String()},
      firebase: {},
      now: now,
    );
    expect(
      missing.firstWhere((item) => item.component == 'DHT11').state,
      ConnectionStateKind.notConfigured,
    );

    final online = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {
        'readings_at': now.toIso8601String(),
        'dht11_readings_at': now.toIso8601String(),
        'dht11_online': true,
      },
      firebase: {},
      now: now,
    );
    expect(
      online.firstWhere((item) => item.component == 'DHT11').state,
      ConnectionStateKind.online,
    );

    final staleDht = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {
        'readings_at': now.toIso8601String(),
        'dht11_readings_at': now
            .subtract(const Duration(minutes: 6))
            .toIso8601String(),
        'dht11_online': true,
      },
      firebase: {},
      now: now,
    );
    expect(
      staleDht.firstWhere((item) => item.component == 'DHT11').state,
      ConnectionStateKind.stale,
    );

    final offline = connectionHealth(
      checked: true,
      piOnline: true,
      telemetry: {
        'readings_at': now.toIso8601String(),
        'dht11_readings_at': now.toIso8601String(),
        'dht11_online': false,
      },
      firebase: {},
      now: now,
    );
    expect(
      offline.firstWhere((item) => item.component == 'DHT11').state,
      ConnectionStateKind.disconnected,
    );
  });
}
