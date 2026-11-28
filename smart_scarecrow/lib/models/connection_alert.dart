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

List<ConnectionAlert> connectionHealth({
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
  final timestamp = DateTime.tryParse(
    telemetry['readings_at']?.toString() ?? '',
  );
  final fresh =
      timestamp != null &&
      !timestamp.isAfter(now) &&
      now.difference(timestamp) < const Duration(minutes: 5);
  for (final entry in {
    'ESP32': 'esp32_online',
    'Camera': 'camera_online',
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
    final state = !configured
        ? ConnectionStateKind.notConfigured
        : !piOnline
        ? ConnectionStateKind.unknown
        : !fresh
        ? ConnectionStateKind.stale
        : reported == false
        ? ConnectionStateKind.disconnected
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
