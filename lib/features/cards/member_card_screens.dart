import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/admin_provider.dart';
import '../../core/cards_remote.dart';
import '../../core/l10n.dart';
import '../../core/member_card_provider.dart';
import '../../core/theme.dart';
import '../../models/admin.dart';
import '../../models/blood.dart' show maskName;
import '../../models/member_card.dart';
import '../../widgets/common.dart';
import '../../widgets/shifa_ui.dart' show MenuRow;
import '../summons/summons_screens.dart' show loadPdfAssets;
import 'card_scanner.dart';
import 'member_card_pdf.dart';

/// Public address of the app, used in the QR code so any phone camera opens
/// the verification page.
const _publicSite = 'https://elmahajaelbeidda-arch.github.io/proje-medical/';

String verifyUrl(MemberCard c) {
  final base = Uri.base;
  final site = (base.scheme == 'http' || base.scheme == 'https')
      ? '${base.origin}${base.path.replaceFirst(RegExp(r'admin/$'), '')}'
      : _publicSite;
  return '$site#/verify-card?n=${c.number}&c=${c.verificationCode}';
}

String _d(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String _fileName(MemberCard c) => 'carte-${c.number}.pdf';

Future<Uint8List?> _pdf(BuildContext context, MemberCard c) async {
  final lang = Localizations.localeOf(context).languageCode;
  final messenger = ScaffoldMessenger.of(context);
  final failed = context.tr('summons_failed');
  try {
    return await buildMemberCardPdf(
      c,
      await loadPdfAssets(),
      verifyUrl: verifyUrl(c),
      tr: (k) => AppStrings.of(lang, k),
      rtl: lang == 'ar',
    );
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(failed)));
    return null;
  }
}

Future<void> downloadMemberCard(BuildContext context, MemberCard c) async {
  final bytes = await _pdf(context, c);
  if (bytes == null) return;
  await Printing.sharePdf(bytes: bytes, filename: _fileName(c));
}

Future<void> printMemberCard(BuildContext context, MemberCard c) async {
  final bytes = await _pdf(context, c);
  if (bytes == null) return;
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: _fileName(c));
}

// ---------------------------------------------------------------------------
// On-screen card
// ---------------------------------------------------------------------------

class MemberCardView extends StatelessWidget {
  const MemberCardView({super.key, required this.card});
  final MemberCard card;

  @override
  Widget build(BuildContext context) {
    final c = card;
    final text = Theme.of(context).textTheme;

    Widget line(String label, String value, {bool ltr = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          Text('$label: ', style: text.bodySmall),
          Flexible(
            child: Text(
              value.isEmpty ? '—' : value,
              textDirection: ltr ? TextDirection.ltr : null,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );

    // On wide screens (computer, tablet) the card keeps the size of a real
    // card instead of filling the window, so the QR code stays small.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: _face(context, c, text, line),
      ),
    );
  }

  Widget _face(
    BuildContext context,
    MemberCard c,
    TextTheme text,
    Widget Function(String, String, {bool ltr}) line,
  ) {
    return AspectRatio(
      aspectRatio: 85.6 / 54,
      child: Card(
        clipBehavior: Clip.antiAlias,
        color: AppColors.surface,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: AppColors.primary),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: AppColors.primary,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Image.asset('assets/images/logo_icon.png'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('app_name'),
                      style: TextStyle(
                        color: AppColors.onPrimary,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    context.tr('mc_title'),
                    style: TextStyle(
                      color: AppColors.onPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.topStart,
                        child: SizedBox(
                          width: 200,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Pill(
                                label:
                                    '${context.tr('mc_kind_${c.kind.name}')} • ${context.tr(c.detailKey)}',
                                color: AppColors.secondary,
                              ),
                              const SizedBox(height: 4),
                              line(
                                context.tr('mc_number'),
                                c.number,
                                ltr: true,
                              ),
                              line(
                                context.tr(
                                  c.kind == MemberKind.facility
                                      ? 'mc_id_facility'
                                      : 'mc_id_person',
                                ),
                                c.maskedIdValue,
                                ltr: true,
                              ),
                              line(
                                context.tr('mc_expires'),
                                _d(c.expiresAt),
                                ltr: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      children: [
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: QrImageView(
                              data: verifyUrl(c),
                              padding: EdgeInsets.zero,
                              backgroundColor: AppColors.surface,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          c.verificationCode,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.5,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (c.suspended)
              Container(
                color: AppColors.emergency,
                padding: const EdgeInsets.all(4),
                child: Text(
                  context.tr('cc_suspended'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.onPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CardPage extends StatelessWidget {
  const _CardPage({required this.card, this.extra = const []});
  final MemberCard card;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      MemberCardView(card: card),
      if (card.suspended) ...[
        const SizedBox(height: 10),
        Text(
          context.tr('mc_suspended_note'),
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.emergency),
        ),
      ],
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: () => downloadMemberCard(context, card),
              icon: const Icon(LucideIcons.download),
              label: Text(context.tr('summons_download')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: () => printMemberCard(context, card),
              icon: const Icon(LucideIcons.printer),
              label: Text(context.tr('summons_print')),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        context.tr('mc_print_hint'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      ...extra,
    ],
  );
}

// ---------------------------------------------------------------------------
// The signed-in user's card
// ---------------------------------------------------------------------------

class MyMemberCardScreen extends ConsumerWidget {
  const MyMemberCardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(myMemberCardProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('mc_title'))),
      body: card == null
          ? EmptyState(
              icon: LucideIcons.hourglass,
              message: context.tr('mc_pending'),
            )
          : _CardPage(card: card),
    );
  }
}

/// Menu entry used in every account (patient, doctor, psychiatrist,
/// facility).
/// The same entry in the profile's menu style.
class MyCardRow extends StatelessWidget {
  const MyCardRow({super.key});
  @override
  Widget build(BuildContext context) => MenuRow(
    icon: LucideIcons.idCard,
    title: context.tr('mc_title'),
    onTap: () => context.push('/my-card'),
  );
}

class MyCardTile extends StatelessWidget {
  const MyCardTile({super.key});
  @override
  Widget build(BuildContext context) => MenuTile(
    icon: LucideIcons.idCard,
    title: context.tr('mc_title'),
    onTap: () => context.push('/my-card'),
  );
}

// ---------------------------------------------------------------------------
// Team: any card, with suspend / reactivate
// ---------------------------------------------------------------------------

class _SuspendButton extends ConsumerWidget {
  const _SuspendButton({required this.card});
  final MemberCard card;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.read(suspendedCardsProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: card.suspended
          ? FilledButton.tonalIcon(
              onPressed: () {
                n.reactivate(card.number, holderId: card.holderId);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.tr('mc_reactivated_msg'))),
                );
              },
              icon: const Icon(LucideIcons.badgeCheck),
              label: Text(context.tr('mc_reactivate')),
            )
          : OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.emergency,
              ),
              onPressed: () {
                n.suspend(card.number, holderId: card.holderId);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.tr('mc_suspended_msg'))),
                );
              },
              icon: const Icon(LucideIcons.ban),
              label: Text(context.tr('mc_suspend')),
            ),
    );
  }
}

class CommitteeMemberCardScreen extends ConsumerWidget {
  const CommitteeMemberCardScreen({super.key, required this.holderId});
  final String holderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    MemberCard? card;
    for (final c in ref.watch(memberCardsProvider)) {
      if (c.holderId == holderId) card = c;
    }
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('mc_title'))),
      body: card == null
          ? EmptyState(
              icon: LucideIcons.idCard,
              message: context.tr('mc_pending'),
            )
          : _CardPage(
              card: card,
              extra: [_SuspendButton(card: card)],
            ),
    );
  }
}

/// Small button for the team's review cards.
class ViewMemberCardButton extends StatelessWidget {
  const ViewMemberCardButton({super.key, required this.holderId});
  final String holderId;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => context.push('/committee/card/$holderId'),
    icon: const Icon(LucideIcons.idCard),
    label: Text(context.tr('mc_view')),
  );
}

// ---------------------------------------------------------------------------
// Public verification page (opened by the QR code)
// ---------------------------------------------------------------------------

class VerifyCardScreen extends ConsumerStatefulWidget {
  const VerifyCardScreen({super.key, this.number, this.code});
  final String? number;
  final String? code;
  @override
  ConsumerState<VerifyCardScreen> createState() => _VerifyCardScreenState();
}

class _VerifyCardScreenState extends ConsumerState<VerifyCardScreen> {
  late final _input = TextEditingController(
    text: widget.number == null
        ? ''
        : '${widget.number} ${widget.code ?? ''}'.trim(),
  );
  (String, String)? _query;

  /// Real accounts: checked by the server, which holds the signing key.
  Future<(CardCheck, MemberCard?)>? _server;

  @override
  void initState() {
    super.initState();
    if (widget.number != null && widget.code != null) {
      _ask((widget.number!.toUpperCase(), widget.code!.toUpperCase()));
    }
  }

  void _ask((String, String) q) {
    _query = q;
    _server = CardsRemote.enabled && !q.$1.startsWith('SL-F')
        ? const CardsRemote().verify(q.$1, q.$2)
        : null;
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final q = await scanCardQr(context);
    if (q != null && mounted) setState(() => _ask(q));
  }

  void _verify() {
    final q = parseCardInput(_input.text);
    if (q == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr('mc_bad_input'))));
      return;
    }
    setState(() => _ask(q));
  }

  @override
  Widget build(BuildContext context) {
    final admin = ref.watch(adminProvider);
    final isTeam =
        admin.can(AdminPermission.manageCards) ||
        admin.can(AdminPermission.manageRegistrations);
    final cards = ref.watch(memberCardsProvider);
    final result = _query == null
        ? null
        : checkCard(cards, _query!.$1, _query!.$2);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('mc_verify_title'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Main way: scan the QR code printed on the card.
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CircleAvatar(
                    radius: 38,
                    backgroundColor: AppColors.secondary,
                    child: Icon(
                      LucideIcons.scanQrCode,
                      size: 40,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr('mc_scan_lead'),
                    textAlign: TextAlign.center,
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr('mc_scan_desc'),
                    textAlign: TextAlign.center,
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 54),
                    ),
                    onPressed: _scan,
                    icon: const Icon(LucideIcons.scanQrCode),
                    label: Text(context.tr('mc_scan_btn')),
                  ),
                ],
              ),
            ),
          ),
          // Backup when no camera is available.
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: false,
            title: Text(
              context.tr('mc_manual_title'),
              style: text.bodyMedium?.copyWith(color: AppColors.grey),
            ),
            children: [
              TextField(
                controller: _input,
                textDirection: TextDirection.ltr,
                onSubmitted: (_) => _verify(),
                decoration: InputDecoration(
                  labelText: context.tr('mc_verify_input'),
                  hintText: context.tr('mc_verify_input_hint'),
                  prefixIcon: const Icon(LucideIcons.keyboard),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _verify,
                icon: const Icon(LucideIcons.shieldCheck),
                label: Text(context.tr('mc_verify_btn')),
              ),
              const SizedBox(height: 8),
            ],
          ),
          if (_server != null) ...[
            const SizedBox(height: 16),
            FutureBuilder(
              future: _server,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Text(
                    context.tr('mc_verify_offline'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.emergency),
                  );
                }
                final r = snap.data;
                if (r == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _Result(check: r.$1, card: r.$2, isTeam: isTeam);
              },
            ),
          ] else if (result != null) ...[
            const SizedBox(height: 16),
            _Result(check: result.$1, card: result.$2, isTeam: isTeam),
          ],
        ],
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({
    required this.check,
    required this.card,
    required this.isTeam,
  });
  final CardCheck check;
  final MemberCard? card;
  final bool isTeam;

  @override
  Widget build(BuildContext context) {
    final ok = check == CardCheck.valid;
    final color = switch (check) {
      CardCheck.valid => AppColors.success,
      CardCheck.expired => AppColors.warning,
      _ => AppColors.emergency,
    };
    final c = card;
    // Result on a light tint of its colour (no thick border).
    return Card(
      color: switch (check) {
        CardCheck.valid => AppColors.answeredSoft,
        CardCheck.expired => AppColors.reviewingSoft,
        _ => AppColors.emergencySoft,
      },
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  ok ? LucideIcons.badgeCheck : LucideIcons.shieldAlert,
                  color: color,
                  size: 36,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('cc_${check.name}'),
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                    ),
                  ),
                ),
              ],
            ),
            if (c != null) ...[
              const Divider(height: 24),
              // The public sees initials only; the team sees the full name.
              Text(
                isTeam || c.kind == MemberKind.facility
                    ? c.name
                    : maskName(c.name),
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              Text(
                '${context.tr('mc_kind_${c.kind.name}')} • ${context.tr(c.detailKey)}',
              ),
              const SizedBox(height: 6),
              Text('${context.tr('mc_number')}: ${c.number}'),
              Text(
                '${context.tr('mc_issued')}: ${_d(c.issuedAt)} — ${context.tr('mc_expires')}: ${_d(c.expiresAt)}',
              ),
              if (isTeam) _SuspendButton(card: c),
              if (isTeam)
                TextButton.icon(
                  onPressed: () =>
                      context.push('/committee/card/${c.holderId}'),
                  icon: const Icon(LucideIcons.idCard),
                  label: Text(context.tr('mc_view')),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
