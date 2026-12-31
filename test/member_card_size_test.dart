import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shifa/core/l10n.dart';
import 'package:shifa/core/theme.dart';
import 'package:shifa/features/cards/member_card_screens.dart';
import 'package:shifa/models/member_card.dart';

/// On a computer the registration card keeps the size of a real card
/// (its QR code stays small) instead of filling the window.
void main() {
  final issued = DateTime(2026, 10, 13);
  final card = MemberCard(
    number: memberNumber(MemberKind.doctor, 'reg23', issued),
    kind: MemberKind.doctor,
    holderId: 'reg23',
    name: 'د. سارة بن علي',
    idValue: '1054321098',
    detailKey: 'sp_internal',
    city: 'نواكشوط',
    issuedAt: issued,
  );

  for (final width in [390.0, 1920.0]) {
    testWidgets('card width on a ${width.toInt()} px wide screen', (t) async {
      t.view.physicalSize = Size(width, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: AppTheme.light('ar'),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [MemberCardView(card: card)],
            ),
          ),
        ),
      );
      final cardWidth = t.getSize(find.byType(Card)).width;
      final qr = t.getSize(find.byType(QrImageView));
      // The test font is much wider than the app fonts, so long labels can
      // overflow here only; this test checks sizes, not text fitting.
      t.takeException();
      expect(cardWidth, lessThanOrEqualTo(520));
      expect(qr.width, lessThan(cardWidth / 2));
      if (width < 520) expect(cardWidth, width - 32);
    });
  }
}
