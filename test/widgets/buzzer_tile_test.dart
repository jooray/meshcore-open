import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/widgets/buzzer_tile.dart';

final _l10n = AppLocalizationsEn();

/// Answers like companion firmware v1.19.
class _FakeRadio extends MeshCoreConnector {
  _FakeRadio({this.hasBuzzer = true});

  final bool hasBuzzer;
  bool reject = false;
  String buzzer = 'on';
  final List<String> commands = [];

  @override
  bool get isConnected => true;
  @override
  bool get supportsCompanionCli => true;
  @override
  String get selfPublicKeyHex => 'ab' * 32;

  @override
  Future<String> runCompanionCliCommand(
    String command, {
    bool expectReply = true,
  }) async {
    commands.add(command);
    if (!hasBuzzer) return 'Unknown command';
    if (command == 'get buzzer') return '> $buzzer';
    if (reject) return 'Error: state must be on or off';
    buzzer = command.split(' ').last;
    return 'OK';
  }
}

Future<void> _pump(WidgetTester tester, _FakeRadio radio) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: radio,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: BuzzerTile()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _on(WidgetTester tester) =>
    tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value;

void main() {
  testWidgets('shows the state of the radio and changes it', (tester) async {
    final radio = _FakeRadio();
    await _pump(tester, radio);
    expect(find.text(_l10n.settings_buzzer), findsOneWidget);
    expect(_on(tester), isTrue);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(radio.commands, ['get buzzer', 'set buzzer off', 'get buzzer']);
    expect(_on(tester), isFalse);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('goes back and says so when the radio refuses', (tester) async {
    final radio = _FakeRadio()..reject = true;
    await _pump(tester, radio);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(_on(tester), isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('hidden on a radio without a buzzer', (tester) async {
    await _pump(tester, _FakeRadio(hasBuzzer: false));
    expect(find.byType(SwitchListTile), findsNothing);
  });
}
