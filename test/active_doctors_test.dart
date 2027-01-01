import 'package:flutter_test/flutter_test.dart';
import 'package:shifa/core/admin_data.dart';
import 'package:shifa/data/mock_data.dart';
import 'package:shifa/models/models.dart';
import 'package:shifa/models/registration.dart';

Registration _doctor(String id, String name, ReviewStatus status) =>
    Registration(
      id: id,
      role: UserRole.doctor,
      name: name,
      phone: '44524757',
      idNumber: '1054321098',
      specialtyId: 'endo',
      status: status,
      createdAt: DateTime(2026, 12, 30),
    );

void main() {
  tearDown(() => MockData.live = false);

  test('real server: approved doctors are listed, others are not', () {
    MockData.live = true;
    final list = activeDoctors([
      _doctor('uid-1', 'د. عزيز', ReviewStatus.approved),
      _doctor('uid-2', 'د. منتظر', ReviewStatus.pending),
      _doctor('uid-3', 'د. مرفوض', ReviewStatus.rejected),
    ]);
    expect(list.map((d) => d.id), ['uid-1']);
    expect(list.single.specialtyId, 'endo');
    expect(list.single.rating, 0);
  });

  test('demo: demo doctors kept, same doctor not counted twice', () {
    final demo = MockData.doctors.first;
    final list = activeDoctors([
      _doctor(demo.id, demo.name, ReviewStatus.approved),
    ]);
    expect(list.length, MockData.doctors.length);
  });
}
