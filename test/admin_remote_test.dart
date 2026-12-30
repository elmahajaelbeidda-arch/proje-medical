import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shifa/core/admin_provider.dart';
import 'package:shifa/core/admin_remote.dart';
import 'package:shifa/models/admin.dart';

void main() {
  StaffRow staff(String id, String email, String role) => StaffRow.fromJson({
    'user_id': id,
    'email': email,
    'name': email,
    'role': role,
    'active': true,
    'created_at': '2026-11-23T10:00:00Z',
  });

  test('a server session starts empty, then the saved data comes back', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(adminProvider.notifier);
    final team = [
      staff('u1', 'admin1@chifa.linnas.app', 'superAdmin'),
      staff('u2', 'admin2@chifa.linnas.app', 'superAdmin'),
    ];

    // First sign-in: nothing saved yet, no demo data.
    n.openRemote(RemoteSession('u1', team, null));
    var s = c.read(adminProvider);
    expect(s.remote, isTrue);
    expect(s.me!.email, 'admin1@chifa.linnas.app');
    expect(s.me!.role, AdminRole.superAdmin);
    expect(s.donations, isEmpty);
    expect(s.announcements, isEmpty);

    // Changes, then what would be saved on the server.
    n.addAnnouncement('حملة تبرع', 'السبت القادم');
    n.setSection(AppSection.blood, false);
    final sections = n.serverSections();
    final public = n.serverPublic();
    // What the server gives back: the sections merged.
    final saved = <String, dynamic>{
      for (final part in sections.values) ...part,
    };
    expect(saved.containsKey('admins'), isFalse); // passwords never saved
    expect(saved.containsKey('audit'), isFalse); // audit: its own table
    expect((public['announcements'] as List).length, 1);

    // Another manager signs in: same data.
    n.logout();
    n.openRemote(RemoteSession('u2', team, saved));
    s = c.read(adminProvider);
    expect(s.me!.email, 'admin2@chifa.linnas.app');
    expect(s.announcements.single.title, 'حملة تبرع');
    expect(s.settings.enabled(AppSection.blood), isFalse);
    expect(s.audit.any((a) => a.action == 'au_login'), isTrue);

    // The users' app applies the public part.
    final users = ProviderContainer();
    addTearDown(users.dispose);
    users.read(adminProvider.notifier).applyPublic(public);
    final u = users.read(adminProvider);
    expect(u.announcements.single.title, 'حملة تبرع');
    expect(u.settings.enabled(AppSection.blood), isFalse);
  });

  test('each role saves only its own sections; audit sent once', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(adminProvider.notifier);
    n.openRemote(
      RemoteSession(
        'f1',
        [staff('f1', 'fin@x.app', 'finance')],
        {
          'audit': [
            auditJsonFromRow({
              'id': 7,
              'at': '2026-12-01T10:00:00Z',
              'actor': 'u1',
              'actor_name': 'المدير',
              'action': 'au_login',
            }),
          ],
        },
      ),
    );
    expect(n.writableSections(), {'finance'});
    // The entry read from the server is never sent again; the sign-in is.
    final toSend = n.auditToSend({});
    expect(toSend.map((a) => a.action), ['au_login']);
    expect(toSend.single.id.startsWith('srv-'), isFalse);
    expect(n.auditToSend({toSend.single.id}), isEmpty);
    expect(c.read(adminProvider).audit.length, 2);

    final m = ProviderContainer();
    addTearDown(m.dispose);
    m
        .read(adminProvider.notifier)
        .openRemote(
          RemoteSession('a1', [
            staff('a1', 'admin1@chifa.linnas.app', 'superAdmin'),
          ], null),
        );
    expect(
      m.read(adminProvider.notifier).writableSections(),
      adminStoreSections.keys.toSet(),
    );
  });
}
