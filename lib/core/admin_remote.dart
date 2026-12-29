/// The dashboard on the server (Supabase): real sign-in of the team, and
/// the dashboard data saved for everyone (see supabase/migrations/0004 and
/// 0009: data in sections, each readable and writable by the roles that
/// need it; append-only audit log; two-factor sign-in with Supabase MFA).
///
/// Without a configured server (SUPABASE_URL / SUPABASE_ANON_KEY at build
/// time) the dashboard keeps working on demo accounts, in memory.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/aid/aid_repository.dart' show supabaseConfigured;
import '../models/admin.dart';

class StaffRow {
  final String userId;
  final String email;
  final String name;
  final AdminRole role;
  final bool active;
  final DateTime createdAt;
  const StaffRow({
    required this.userId,
    required this.email,
    required this.name,
    required this.role,
    required this.active,
    required this.createdAt,
  });

  factory StaffRow.fromJson(Map<String, dynamic> j) => StaffRow(
    userId: j['user_id'] as String,
    email: j['email'] as String? ?? '',
    name: j['name'] as String? ?? '',
    role: AdminRole.values.firstWhere(
      (r) => r.name == j['role'],
      orElse: () => AdminRole.followUp,
    ),
    active: j['active'] as bool? ?? true,
    createdAt:
        DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
  );

  AdminAccount toAccount() => AdminAccount(
    id: userId,
    name: name.isEmpty ? email : name,
    email: email,
    // The password lives on the server (Supabase Auth), never here.
    salt: '',
    passwordHash: '',
    role: role,
    permissions: rolePermissions(role),
    active: active,
    createdAt: createdAt,
  );
}

/// Why a server sign-in failed.
enum RemoteLoginError { wrongPassword, notStaff, disabled, network, needCode }

/// The dashboard data saved on the server, by section (see 0009): each
/// section holds these keys of the dashboard data.
const adminStoreSections = <String, List<String>>{
  'public': ['settings', 'announcements'],
  'finance': ['donations', 'expenses'],
  'facilities': ['services', 'agreements'],
  'cases': ['caseDecisions'],
  'doctors': ['evaluations'],
  'messages': ['messages'],
  'cards': ['cardRenewals', 'suspendedAccounts'],
};

/// An audit row of the server, in the dashboard's JSON shape. Its id starts
/// with «srv-»: it is never sent again.
Map<String, dynamic> auditJsonFromRow(Map<String, dynamic> r) => {
  'id': 'srv-${r['id']}',
  'at': r['at'] as String,
  'adminId': r['actor'] as String? ?? '-',
  'adminName': r['actor_name'] as String? ?? '',
  'action': r['action'] as String? ?? '',
  'target': r['target'] as String? ?? '',
  'details': r['details'] as String? ?? '',
  'sensitive': r['sensitive'] as bool? ?? false,
};

/// A new authenticator app being linked.
class TotpEnrollment {
  final String factorId;
  final String uri;
  final String secret;
  const TotpEnrollment(this.factorId, this.uri, this.secret);
}

class RemoteLoginException implements Exception {
  final RemoteLoginError error;
  const RemoteLoginException(this.error);
}

/// What a successful sign-in brings back.
class RemoteSession {
  final String userId;
  final List<StaffRow> staff;

  /// Saved dashboard data, every section this member may read, with the
  /// latest audit entries (null the very first time).
  final Map<String, dynamic>? state;
  const RemoteSession(this.userId, this.staff, this.state);
}

class AdminRemote {
  const AdminRemote();

  static bool get enabled => supabaseConfigured;

  SupabaseClient get _db => Supabase.instance.client;

  Future<RemoteSession> signIn(String email, String password) async {
    try {
      await _db.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
    } on AuthException {
      throw const RemoteLoginException(RemoteLoginError.wrongPassword);
    } catch (_) {
      throw const RemoteLoginException(RemoteLoginError.network);
    }
    // An authenticator app is linked: its code is asked next.
    if (_needsCode()) {
      throw const RemoteLoginException(RemoteLoginError.needCode);
    }
    return _openSession();
  }

  bool _needsCode() {
    final l = _db.auth.mfa.getAuthenticatorAssuranceLevel();
    return l.nextLevel == AuthenticatorAssuranceLevels.aal2 &&
        l.currentLevel != AuthenticatorAssuranceLevels.aal2;
  }

  /// Second step: the 6-digit code of the authenticator app.
  Future<RemoteSession> verifyCode(String code) async {
    try {
      final factors = await _db.auth.mfa.listFactors();
      final f = factors.totp.firstOrNull;
      if (f == null) {
        throw const RemoteLoginException(RemoteLoginError.wrongPassword);
      }
      await _db.auth.mfa.challengeAndVerify(factorId: f.id, code: code.trim());
    } on RemoteLoginException {
      rethrow;
    } on AuthException {
      throw const RemoteLoginException(RemoteLoginError.wrongPassword);
    } catch (_) {
      throw const RemoteLoginException(RemoteLoginError.network);
    }
    return _openSession();
  }

  /// Session kept by Supabase from an earlier visit, if any (not when the
  /// code of the authenticator app is still to be entered).
  Future<RemoteSession?> resume() async {
    if (_db.auth.currentUser == null) return null;
    try {
      if (_needsCode()) return null;
      return await _openSession();
    } catch (_) {
      return null;
    }
  }

  // ---------- Two-factor (Supabase MFA) ------------------------------------

  /// Has the signed-in member linked an authenticator app?
  Future<bool> hasTotp() async {
    final factors = await _db.auth.mfa.listFactors();
    return factors.totp.isNotEmpty;
  }

  /// Starts linking an app: shows a QR code, then [confirmTotp].
  Future<TotpEnrollment> enrollTotp(String account) async {
    // A link started earlier and never confirmed is removed first.
    final factors = await _db.auth.mfa.listFactors();
    for (final f in factors.all) {
      if (f.factorType == FactorType.totp &&
          f.status != FactorStatus.verified) {
        await _db.auth.mfa.unenroll(f.id);
      }
    }
    final r = await _db.auth.mfa.enroll(
      factorType: FactorType.totp,
      issuer: 'Shifa Linnas',
      friendlyName: account,
    );
    return TotpEnrollment(r.id, r.totp!.uri, r.totp!.secret);
  }

  /// Confirms the link with a code from the app (true when it is right).
  Future<bool> confirmTotp(String factorId, String code) async {
    try {
      await _db.auth.mfa.challengeAndVerify(
        factorId: factorId,
        code: code.trim(),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Removes my authenticator app (needs this session's code first).
  Future<void> removeMyTotp() async {
    final factors = await _db.auth.mfa.listFactors();
    for (final f in factors.all) {
      await _db.auth.mfa.unenroll(f.id);
    }
  }

  /// General manager: removes the app of a member who lost their phone.
  Future<void> resetStaffTotp(String userId) =>
      _db.rpc('reset_staff_mfa', params: {'p_user': userId});

  Future<RemoteSession> _openSession() async {
    final uid = _db.auth.currentUser!.id;
    final List<dynamic> rows;
    try {
      rows = await _db.from('admin_staff').select();
    } catch (_) {
      throw const RemoteLoginException(RemoteLoginError.network);
    }
    final staff = [
      for (final r in rows) StaffRow.fromJson(r as Map<String, dynamic>),
    ];
    final me = staff.where((s) => s.userId == uid).firstOrNull;
    if (me == null) {
      await _db.auth.signOut();
      throw const RemoteLoginException(RemoteLoginError.notStaff);
    }
    if (!me.active) {
      await _db.auth.signOut();
      throw const RemoteLoginException(RemoteLoginError.disabled);
    }
    // Only the sections this member may read come back (see 0009).
    final List<dynamic> stored = await _db
        .from('admin_store')
        .select('id, data');
    final byId = {
      for (final r in stored.cast<Map<String, dynamic>>())
        r['id'] as String: r['data'] as Map<String, dynamic>,
    };
    Map<String, dynamic>? data;
    if (byId.isNotEmpty) {
      // The old single copy first, then the sections over it.
      data = {...?byId['state']};
      data.remove('audit');
      for (final e in byId.entries) {
        if (e.key == 'state') continue;
        // The public list of suspended facilities is a copy of 'cards'.
        data.addAll(
          {...e.value}..remove(e.key == 'public' ? 'suspendedAccounts' : ''),
        );
      }
    }
    List<dynamic> audit = const [];
    try {
      audit = await _db
          .from('admin_audit')
          .select()
          .order('at', ascending: false)
          .limit(3000);
    } catch (_) {
      // Not readable for this role.
    }
    if (audit.isNotEmpty) {
      (data ??= {})['audit'] = [
        for (final r in audit.cast<Map<String, dynamic>>()) auditJsonFromRow(r),
      ];
    }
    return RemoteSession(uid, staff, data);
  }

  Future<void> signOut() => _db.auth.signOut();

  /// Checks the current password, then sets the new one.
  Future<bool> changePassword(String current, String next) async {
    final email = _db.auth.currentUser?.email;
    if (email == null) return false;
    try {
      await _db.auth.signInWithPassword(email: email, password: current);
      await _db.auth.updateUser(UserAttributes(password: next));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Saves the given sections of the dashboard data.
  Future<void> saveSections(Map<String, Map<String, dynamic>> sections) async {
    if (sections.isEmpty) return;
    await _db.from('admin_store').upsert([
      for (final e in sections.entries) {'id': e.key, 'data': e.value},
    ]);
  }

  /// Adds entries to the audit log (the server sets their author and time;
  /// an entry already sent is ignored).
  Future<void> appendAudit(List<AuditEntry> entries) async {
    if (entries.isEmpty) return;
    await _db
        .from('admin_audit')
        .upsert(
          [
            for (final e in entries)
              {
                'client_id': e.id,
                'action': e.action,
                'target': e.target,
                'details': e.details,
                'sensitive': e.sensitive,
              },
          ],
          onConflict: 'client_id',
          ignoreDuplicates: true,
        );
  }

  /// Opens a medical file for 2 hours, with the reason (logged by the
  /// server).
  Future<void> openMedicalRecord(
    String consultationId,
    String reason,
    String label,
  ) => _db.rpc(
    'open_medical_record',
    params: {'p_id': consultationId, 'p_reason': reason, 'p_label': label},
  );

  /// Adds a team member (their account must exist in Supabase Auth).
  Future<void> grantStaff(String email, String name, AdminRole role) async {
    await _db.rpc(
      'grant_staff',
      params: {'p_email': email, 'p_name': name, 'p_role': role.name},
    );
  }

  Future<List<StaffRow>> listStaff() async {
    final List<dynamic> rows = await _db.from('admin_staff').select();
    return [for (final r in rows) StaffRow.fromJson(r as Map<String, dynamic>)];
  }

  Future<void> setStaffActive(String userId, bool active) async {
    await _db
        .from('admin_staff')
        .update({'active': active})
        .eq('user_id', userId);
  }

  /// Users' app: sections on/off, association information, announcements.
  static Future<Map<String, dynamic>?> loadPublic() async {
    if (!enabled) return null;
    try {
      final row = await Supabase.instance.client
          .from('admin_store')
          .select('data')
          .eq('id', 'public')
          .maybeSingle();
      return row == null ? null : row['data'] as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
