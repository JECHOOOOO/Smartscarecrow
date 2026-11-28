import 'package:flutter_test/flutter_test.dart';
import 'package:smart_scarecrow/models/spray_event.dart';

void main() {
  final valid = <String, dynamic>{
    'event_id': 'event-1',
    'area_id': 'A',
    'analysis_id': 'analysis-1',
    'completed_at': '2020-01-01T00:00:00Z',
    'status': 'completed',
    'hardware_confirmed': true,
  };
  test('only confirmed completed events become spray history', () {
    expect(SprayEvent.fromJson(valid).area, 'A');
    expect(
      () => SprayEvent.fromJson({...valid, 'hardware_confirmed': false}),
      throwsFormatException,
    );
    expect(
      () => SprayEvent.fromJson({...valid, 'status': 'requested'}),
      throwsFormatException,
    );
    expect(
      () => SprayEvent.fromJson({...valid, 'area_id': ''}),
      throwsFormatException,
    );
  });
}
