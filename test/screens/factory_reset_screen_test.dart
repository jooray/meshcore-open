import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/pending_command_replies.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/screens/factory_reset_screen.dart';

final _l10n = AppLocalizationsEn();

class _FakeRadio extends MeshCoreConnector {
  bool connected = true;
  bool reject = false;
  int resets = 0;

  @override
  bool get isConnected => connected;
  @override
  String get deviceDisplayName => 'Harbour Node';

  @override
  Future<void> factoryReset() async {
    resets++;
    if (reject) throw const FirmwareCommandException(5);
    connected = false;
    notifyListeners();
  }
}

Future<void> _pump(WidgetTester tester, MeshCoreConnector radio) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: radio,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: FactoryResetScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _button({required bool inDialog}) {
  final button = find.widgetWithText(FilledButton, _l10n.factoryReset_title);
  return inDialog
      ? find.descendant(of: find.byType(AlertDialog), matching: button)
      : button;
}

bool _enabled(WidgetTester tester, Finder button) =>
    tester.widget<FilledButton>(button).onPressed != null;

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_button(inDialog: false));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'reset');
  await tester.pump();
  await tester.tap(_button(inDialog: true));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('resets only after the word is typed, then says what to do', (
    tester,
  ) async {
    final radio = _FakeRadio();
    await _pump(tester, radio);
    expect(find.text(_l10n.factoryReset_identity), findsOneWidget);

    await tester.tap(_button(inDialog: false));
    await tester.pumpAndSettle();
    expect(
      find.text(_l10n.factoryReset_confirmMessage('Harbour Node')),
      findsOneWidget,
    );
    expect(_enabled(tester, _button(inDialog: true)), isFalse);
    await tester.enterText(find.byType(TextField), 'RES');
    await tester.pump();
    expect(_enabled(tester, _button(inDialog: true)), isFalse);
    await tester.tap(find.text(_l10n.common_cancel));
    await tester.pumpAndSettle();
    expect(radio.resets, 0);

    await _confirm(tester);
    expect(radio.resets, 1);
    expect(find.text(_l10n.factoryReset_doneInfo), findsOneWidget);
    expect(find.text(_l10n.connectSheet_chooseRadio), findsOneWidget);
    expect(_button(inDialog: false), findsNothing);
  });

  testWidgets('a refused reset keeps the page', (tester) async {
    final radio = _FakeRadio()..reject = true;
    await _pump(tester, radio);
    await _confirm(tester);
    expect(radio.resets, 1);
    expect(find.text(_l10n.factoryReset_doneInfo), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(_enabled(tester, _button(inDialog: false)), isTrue);
  });

  testWidgets('offline, the page can be read but not used', (tester) async {
    await _pump(tester, _FakeRadio()..connected = false);
    expect(find.text(_l10n.factoryReset_identity), findsOneWidget);
    expect(_enabled(tester, _button(inDialog: false)), isFalse);
  });
}
