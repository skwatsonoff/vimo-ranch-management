import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/main.dart' show DevicePerformance;

void main() {
  bool compact(int micros, double hz, {bool web = false, bool previous = false}) =>
      DevicePerformance.frameStyle(List.filled(120, micros),
          hz: hz, web: web, compact: previous);

  test('device budget distinguishes 120 from 60 and respects browser cap', () {
    expect(compact(8100, 120), isFalse);
    expect(compact(11500, 120), isTrue);
    expect(compact(11500, 60), isFalse);
    expect(compact(16667, 120, web: true), isFalse);
    expect(compact(33333, 60, web: true), isTrue);
    expect(compact(6000, 120, previous: true), isFalse);
    expect(compact(8100, 120, previous: true), isTrue);
  });
}
