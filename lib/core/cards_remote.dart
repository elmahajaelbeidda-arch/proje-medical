/// Registration cards on the server (Supabase, see
/// supabase/migrations/0009_security.sql): the number and the check code
/// are made by the server with a secret key, and checked by it, so a card
/// cannot be forged from the app's code.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/member_card.dart';
import '../models/models.dart';
import 'accounts_remote.dart';
import 'admin_provider.dart';
import 'providers.dart';

/// A card as the server knows it.
class ServerCard {
  final String number;
  final String code;
  final bool suspended;
  final DateTime? renewedAt;
  const ServerCard(this.number, this.code, this.suspended, this.renewedAt);
}

class CardsRemote {
  const CardsRemote();

  static bool get enabled => AccountsRemote.enabled;

  SupabaseClient get _db => Supabase.instance.client;

  /// My card, or every card for the team (by account id).
  Future<Map<String, ServerCard>> load() async {
    final List<dynamic> rows = await _db.rpc('member_cards');
    return {
      for (final r in rows.cast<Map<String, dynamic>>())
        r['user_id'] as String: ServerCard(
          r['number'] as String,
          r['code'] as String,
          r['suspended'] as bool? ?? false,
          DateTime.tryParse(r['renewed_at'] as String? ?? '')?.toLocal(),
        ),
    };
  }

  /// Team: suspends or reactivates one card.
  Future<void> setSuspended(String userId, bool suspended) => _db
      .from('profiles')
      .update({'card_suspended': suspended})
      .eq('user_id', userId);

  /// Team: renews a card for one year from today.
  Future<void> renew(String userId) => _db
      .from('profiles')
      .update({'card_renewed_at': DateTime.now().toUtc().toIso8601String()})
      .eq('user_id', userId);

  /// Checks a card with the server (anyone, e.g. after scanning its QR).
  Future<(CardCheck, MemberCard?)> verify(String number, String code) async {
    final Map<String, dynamic> r = await _db.rpc(
      'verify_member_card',
      params: {'p_number': number, 'p_code': code},
    );
    final check = switch (r['result']) {
      'valid' => CardCheck.valid,
      'suspended' => CardCheck.suspended,
      'expired' => CardCheck.expired,
      'wrongCode' => CardCheck.wrongCode,
      _ => CardCheck.unknown,
    };
    if (check == CardCheck.unknown || check == CardCheck.wrongCode) {
      return (check, null);
    }
    final doctor = r['kind'] == 'doctor';
    final specialty = r['specialty'] as String?;
    final issued =
        DateTime.tryParse(r['issued_at'] as String? ?? '')?.toLocal() ??
        DateTime.now();
    final expires = DateTime.tryParse(r['expires_at'] as String? ?? '')
        ?.toLocal();
    return (
      check,
      MemberCard(
        number: number.trim().toUpperCase(),
        kind: doctor ? MemberKind.doctor : MemberKind.patient,
        holderId: r['user_id'] as String? ?? '',
        name: r['name'] as String? ?? '',
        idValue: '',
        detailKey: doctor && specialty != null
            ? Specialty.byId(specialty).key
            : 'role_patient',
        city: '',
        issuedAt: issued,
        suspended: check == CardCheck.suspended,
        // Valid one year from the issue or the last renewal.
        renewedAt: expires == null
            ? null
            : DateTime(expires.year - 1, expires.month, expires.day),
        serverCode: code.trim().toUpperCase(),
      ),
    );
  }
}

/// Cards from the server (empty in the demo, or when not signed in).
class ServerCardsNotifier extends Notifier<Map<String, ServerCard>> {
  @override
  Map<String, ServerCard> build() {
    if (!CardsRemote.enabled) return const {};
    final account = ref.watch(
      authProvider.select((a) => a.loggedIn ? a.registrationId : null),
    );
    final team = ref.watch(
      adminProvider.select((s) => s.remote && s.me != null),
    );
    // Read again after a change by the team (suspension, renewal).
    ref.watch(adminProvider.select((s) => s.cardRenewals));
    ref.watch(adminProvider.select((s) => s.suspendedAccounts));
    if (account == null && !team) return const {};
    refresh();
    return stateOrEmpty;
  }

  Map<String, ServerCard> get stateOrEmpty {
    try {
      return state;
    } catch (_) {
      return const {};
    }
  }

  Future<void> refresh() async {
    try {
      final cards = await const CardsRemote().load();
      if (ref.mounted) state = cards;
    } catch (_) {
      // Kept as is; read again on the next change.
    }
  }
}

final serverCardsProvider =
    NotifierProvider<ServerCardsNotifier, Map<String, ServerCard>>(
      ServerCardsNotifier.new,
    );
