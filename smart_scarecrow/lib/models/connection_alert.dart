enum ConnectionStateKind { online, disconnected, stale, unknown, notConfigured }

class ConnectionAlert {
  const ConnectionAlert(this.component, this.state, this.message);
  final String component;
  final ConnectionStateKind state;
  final String message;
  bool get requiresAttention =>
      state == ConnectionStateKind.disconnected ||
      state == ConnectionStateKind.stale;
}

bool _isFreshTimestamp(dynamic raw, DateTime now) {
  final timestamp = DateTime.tryParse(raw?.toString() ?? '');
  return timestamp != null &&
      !timestamp.isAfter(now.add(const Duration(minutes: 1))) &&
      now.difference(timestamp) < const Duration(minutes: 5);
}

bool sensorIsFresh(dynamic raw, DateTime now, {required bool viaCloud}) {
  final stamp = DateTime.tryParse(raw?.toString() ?? '');
  // The Pi polls every 3 seconds but idle cloud snapshots are a minute apart.
  return stamp != null &&
      !stamp.isAfter(now.add(const Duration(seconds: 10))) &&
      now.difference(stamp) < Duration(seconds: viaCloud ? 100 : 25);
}

List<ConnectionAlert> connectionHealth({
  bool viaCloud = false,
  required bool checked,
  required bool piOnline,
  required Map<String, dynamic> telemetry,
  required Map<String, dynamic> firebase,
  required DateTime now,
}) {
  final alerts = <ConnectionAlert>[
    ConnectionAlert(
      'Raspberry Pi',
      !checked
          ? ConnectionStateKind.unknown
          : piOnline
          ? ConnectionStateKind.online
          : ConnectionStateKind.disconnected,
      !checked
          ? 'Checking connection…'
          : piOnline
          ? 'Live feed reachable'
          : 'Cannot reach Pi. Check power and same-Wi-Fi connection.',
    ),
  ];
  final fresh = _isFreshTimestamp(telemetry['readings_at'], now);
  for (final entry in {
    'ESP32': 'esp32_online',
    'Camera': 'camera_online',
    'DHT22': 'dht22_online',
    'HuskyLens': 'huskylens_online',
    'Sprayer': 'sprayer_online',
    'Solar monitor': 'solar_online',
  }.entries) {
    final reported = telemetry[entry.value];
    final configured =
        (telemetry['configured_components'] is List &&
            (telemetry['configured_components'] as List).contains(
              entry.value,
            )) ||
        reported is bool;
    final componentFresh = switch (entry.value) {
      'huskylens_online' => sensorIsFresh(
        telemetry['huskylens_readings_at'], now, viaCloud: viaCloud,
      ),
      'dht22_online' => sensorIsFresh(
        telemetry['dht22_readings_at'], now, viaCloud: viaCloud,
      ),
      'esp32_online' => sensorIsFresh(
        telemetry['esp32_readings_at'], now, viaCloud: viaCloud,
      ),
      _ => fresh,
    };
    final state = !configured
        ? ConnectionStateKind.notConfigured
        : !piOnline
        ? ConnectionStateKind.unknown
        : reported == false
        ? ConnectionStateKind.disconnected
        : !componentFresh
        ? ConnectionStateKind.stale
        : reported == true
        ? ConnectionStateKind.online
        : ConnectionStateKind.unknown;
    alerts.add(
      ConnectionAlert(entry.key, state, switch (state) {
        ConnectionStateKind.online => 'Connected • recent hardware heartbeat',
        ConnectionStateKind.disconnected =>
          'Hardware reports disconnected. Check power and cable/link.',
        ConnectionStateKind.stale =>
          'No recent heartbeat. Check device connection.',
        ConnectionStateKind.notConfigured =>
          'Not configured • no hardware status source yet',
        ConnectionStateKind.unknown =>
          'Cannot verify while Pi/status source is unavailable',
      }),
    );
  }
  final syncTime = DateTime.tryParse(firebase['checked_at']?.toString() ?? '');
  final syncFresh =
      syncTime != null &&
      !syncTime.isAfter(now) &&
      now.difference(syncTime) < const Duration(minutes: 2);
  final cloudState = !piOnline || !syncFresh
      ? ConnectionStateKind.unknown
      : firebase['connected'] == false
      ? ConnectionStateKind.disconnected
      : ConnectionStateKind.online;
  alerts.add(
    ConnectionAlert(
      'Firebase sync',
      cloudState,
      cloudState == ConnectionStateKind.online
          ? 'Last sync successful • not a continuous cloud connection check'
          : cloudState == ConnectionStateKind.disconnected
          ? 'Report sync failed; Pi retains pending reports for retry.'
          : 'No recent sync status available',
    ),
  );
  return alerts;
}
