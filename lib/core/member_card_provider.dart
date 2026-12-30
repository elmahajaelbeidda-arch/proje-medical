import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/mock_data.dart';
import '../models/facility.dart';
import '../models/member_card.dart';
import '../models/models.dart';
import '../models/registration.dart';
import 'admin_provider.dart';
import 'cards_remote.dart';
import 'facility_provider.dart';
import 'providers.dart';

/// Card numbers suspended by the association (misuse, duplicate account...).
class SuspendedCardsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// [holderId]: the account of the card, suspended on the server too.
  void suspend(String number, {String? holderId}) {
    state = {...state, number};
    _server(holderId, true);
  }

  void reactivate(String number, {String? holderId}) {
    state = {...state}..remove(number);
    _server(holderId, false);
  }

  void _server(String? holderId, bool suspended) {
    if (holderId == null || !CardsRemote.enabled) return;
    if (!ref.read(adminProvider).remote) return;
    const CardsRemote()
        .setSuspended(holderId, suspended)
        .then((_) => ref.read(serverCardsProvider.notifier).refresh())
        .catchError((_) {});
  }
}

final suspendedCardsProvider =
    NotifierProvider<SuspendedCardsNotifier, Set<String>>(
      SuspendedCardsNotifier.new,
    );

/// Every approved patient, doctor and facility has a card.
final memberCardsProvider = Provider<List<MemberCard>>((ref) {
  final suspendedCards = ref.watch(suspendedCardsProvider);
  final admin = ref.watch(adminProvider);
  // A card is suspended on its own, or with the whole account.
  bool suspendedOf(String number, String holder) =>
      suspendedCards.contains(number) ||
      admin.suspendedAccounts.containsKey(holder);
  final cards = <MemberCard>[];
  // Real accounts: number and code signed by the server.
  final live = CardsRemote.enabled;
  final server = ref.watch(serverCardsProvider);

  for (final r in ref.watch(registrationsProvider)) {
    if (r.status != ReviewStatus.approved) continue;
    final kind = r.isDoctor ? MemberKind.doctor : MemberKind.patient;
    final issued = r.reviewedAt ?? r.createdAt;
    final signed = server[r.id];
    if (live && signed == null) continue;
    final number = signed?.number ?? memberNumber(kind, r.id, issued);
    cards.add(
      MemberCard(
        number: number,
        kind: kind,
        holderId: r.id,
        name: r.name,
        idValue: r.idNumber,
        detailKey: r.isDoctor && r.specialtyId != null
            ? Specialty.byId(r.specialtyId!).key
            : 'role_patient',
        city: _cityOf(r),
        issuedAt: issued,
        suspended: (signed?.suspended ?? false) || suspendedOf(number, r.id),
        renewedAt: signed?.renewedAt ?? admin.cardRenewals[r.id],
        serverCode: signed?.code,
      ),
    );
  }

  for (final f in ref.watch(facilityProvider).facilities) {
    if (!f.isApproved) continue;
    final issued =
        f.history
            .where((e) => e.status == FacilityStatus.approved)
            .map((e) => e.at)
            .lastOrNull ??
        f.createdAt;
    final number = memberNumber(MemberKind.facility, f.id, issued);
    cards.add(
      MemberCard(
        number: number,
        kind: MemberKind.facility,
        holderId: f.id,
        name: f.name,
        idValue: f.licenseNumber,
        detailKey: 'ft_${f.type.name}',
        city: f.city,
        issuedAt: issued,
        suspended: suspendedOf(number, f.id),
        renewedAt: admin.cardRenewals[f.id],
      ),
    );
  }
  return cards;
});

String _cityOf(Registration r) {
  for (final d in MockData.doctors) {
    if (d.name == r.name) return d.city;
  }
  return '';
}

/// Card of the signed-in user (patient, doctor or facility), if approved.
final myMemberCardProvider = Provider<MemberCard?>((ref) {
  final cards = ref.watch(memberCardsProvider);
  final facility = ref.watch(facilitySessionProvider);
  final auth = ref.watch(authProvider);
  String? holder;
  if (facility != null) {
    holder = facility;
  } else if (auth.loggedIn && !auth.isCommittee) {
    holder =
        auth.registrationId ??
        MockData.demoRegistrationId(
          doctor: auth.isDoctor,
          psych: auth.isPsychDoctor,
        );
  }
  if (holder == null) return null;
  for (final c in cards) {
    if (c.holderId == holder) return c;
  }
  return null;
});
