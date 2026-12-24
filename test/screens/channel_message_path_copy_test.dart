import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/models/channel_message.dart';
import 'package:meshcore_open/screens/channel_message_path_screen.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:provider/provider.dart';

final _l10n = AppLocalizationsEn();

Future<void> _pumpPath(
  WidgetTester tester, {
  required List<int> path,
  List<List<int>> variants = const [],
  required int width,
  required bool channelMessage,
}) async {
  final connector = MeshCoreConnector();
  addTearDown(connector.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
        ChangeNotifierProvider<AppSettingsService>(
          create: (_) => AppSettingsService(),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChannelMessagePathScreen(
          channelMessage: channelMessage,
          message: ChannelMessage(
            senderName: 'Alice',
            text: 'hello',
            timestamp: DateTime.utc(2026),
            isOutgoing: false,
            pathBytes: Uint8List.fromList(path),
            pathVariants: [for (final v in variants) Uint8List.fromList(v)],
            pathHashWidth: width,
            channelIndex: 0,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  String? copied;

  setUp(() {
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });

  Future<void> copy(WidgetTester tester, Finder button, String label) async {
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.channelPath_pathCopied), findsOneWidget);
  }

  Finder buttons() => find.byTooltip(_l10n.channelPath_copyPath);

  testWidgets('copies a channel path in both directions', (tester) async {
    await _pumpPath(
      tester,
      path: [0xA1, 0xB2, 0xC3, 0xD4],
      variants: [
        [0x01, 0x02],
      ],
      width: 2,
      channelMessage: true,
    );
    // The other observed path comes first on the page.
    expect(buttons(), findsNWidgets(2));
    await copy(tester, buttons().last, _l10n.channelPath_copyPath);
    expect(copied, 'A1B2,C3D4');
    await copy(tester, buttons().last, _l10n.channelPath_copyPathReversed);
    expect(copied, 'C3D4,A1B2');
    await copy(tester, buttons().first, _l10n.channelPath_copyPath);
    expect(copied, '0102,');
  });

  testWidgets('a direct message copies in the order shown', (tester) async {
    await _pumpPath(
      tester,
      path: [0xA1, 0xB2, 0xC3],
      width: 1,
      channelMessage: false,
    );
    // Its own path is not listed again as another observed one.
    expect(buttons(), findsOneWidget);
    await copy(tester, buttons(), _l10n.channelPath_copyPath);
    expect(copied, 'C3,B2,A1');
    await copy(tester, buttons(), _l10n.channelPath_copyPathReversed);
    expect(copied, 'A1,B2,C3');
  });

  testWidgets('without hops there is nothing to copy', (tester) async {
    await _pumpPath(tester, path: [], width: 1, channelMessage: true);
    expect(buttons(), findsNothing);
  });
}
