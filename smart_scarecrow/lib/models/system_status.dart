class SystemStatus {
  final bool deviceOnline;
  final String lastSeen;
  final String mode;

  const SystemStatus({
    required this.deviceOnline,
    required this.lastSeen,
    required this.mode,
  });

  factory SystemStatus.fromMap(Map<dynamic, dynamic>? data) {
    return SystemStatus(
      deviceOnline: data?['deviceOnline'] == true,
      lastSeen: data?['lastSeen']?.toString() ?? '',
      mode: data?['mode']?.toString() ?? '',
    );
  }
}
