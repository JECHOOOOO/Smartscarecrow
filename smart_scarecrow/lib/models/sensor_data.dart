class SensorData {
  final dynamic temperature;
  final dynamic humidity;
  final String lastUpdated;

  const SensorData({
    required this.temperature,
    required this.humidity,
    required this.lastUpdated,
  });

  factory SensorData.fromMap(Map<dynamic, dynamic>? data) {
    return SensorData(
      temperature: data?['temperature'],
      humidity: data?['humidity'],
      lastUpdated: data?['lastUpdated']?.toString() ?? '',
    );
  }
}
