import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/screens/share_channel_screen.dart';
import 'package:meshcore_open/theme/mesh_theme.dart';
import 'package:meshcore_open/utils/channel_qr.dart';
import 'package:meshcore_open/widgets/qr_code_display.dart';

final _l10n = AppLocalizationsEn();
const _secret = '8b3387e9c5cdea6ac9e5edbaa115cd72';

Future<void> _pump(
  WidgetTester tester, {
  String? region,
  String? communityName,
  double textScale = 1,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: MeshTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: ShareChannelScreen(
        name: '#hiking',
        pskHex: _secret,
        region: region,
        communityName: communityName,
      ),
    ),
  );
}

String _qrData(WidgetTester tester) =>
    tester.widget<QrCodeDisplay>(find.byType(QrCodeDisplay)).data;

void main() {
  testWidgets('shows the code, the warning and copies the link', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(tester);

    expect(find.text(_l10n.shareChannel_warning), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    final link = _qrData(tester);
    expect(parseChannelQr(link)!.name, '#hiking');

    await tester.scrollUntilVisible(find.text(_l10n.shareChannel_copyLink), 80);
    await tester.tap(find.text(_l10n.shareChannel_copyLink));
    await tester.pump();
    expect(copied, link);
  });

  testWidgets('the region can be left out', (tester) async {
    await _pump(tester, region: 'sk');
    expect(parseChannelQr(_qrData(tester))!.region, 'sk');

    await tester.scrollUntilVisible(find.byType(SwitchListTile), 80);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(QrCodeDisplay), -80);
    expect(_qrData(tester), isNot(contains('region_scope')));
  });

  testWidgets('a community channel explains what the code opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, region: 'sk', communityName: 'Valley', textScale: 2);

    await tester.scrollUntilVisible(
      find.text(_l10n.shareChannel_communityNote('Valley')),
      120,
    );
    expect(tester.takeException(), isNull);
  });
}
