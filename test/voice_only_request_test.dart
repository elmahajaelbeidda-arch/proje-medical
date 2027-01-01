import 'package:flutter_test/flutter_test.dart';
import 'package:shifa/core/consultations_remote.dart';

void main() {
  test('a voice-only request is accepted by the server rule', () {
    // Server rule: symptoms between 3 and 4000 characters.
    expect(symptomsForServer('').length, greaterThanOrEqualTo(3));
    expect(symptomsForServer('  ').length, greaterThanOrEqualTo(3));
    expect(symptomsFromServer(symptomsForServer('')), '');
  });

  test('written symptoms are sent and read back unchanged', () {
    const s = 'صداع منذ ثلاثة أيام';
    expect(symptomsForServer(s), s);
    expect(symptomsFromServer(s), s);
    expect(symptomsFromServer(null), '');
  });
}
