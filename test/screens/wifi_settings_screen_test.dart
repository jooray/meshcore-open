import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/screens/wifi_settings_screen.dart';
import 'package:meshcore_open/widgets/mesh_ui.dart';
import 'package:meshcore_open/widgets/reboot_to_apply_card.dart';

final _l10n = AppLocalizationsEn();

/// Answers like companion firmware v1.18 with Wi-Fi.
class _FakeRadio extends MeshCoreConnector {
  bool connected = true;
  bool overTcp = false;
  String enabled = '1';
  String ssid = 'Harbour';
  bool inNetwork = true;

  /// A command the radio answers with an error.
  String? reject;
  bool silent = false;
  final List<String> sets = [];

  @override
  bool get isConnected => connected;
  @override
  bool get supportsCompanionCli => true;
  @override
  bool get isTcpTransportConnected => overTcp;
  @override
  MeshCoreTransportType get activeTransport =>
      overTcp ? MeshCoreTransportType.tcp : MeshCoreTransportType.bluetooth;

  @override
  Future<String> runCompanionCliCommand(
    String command, {
    bool expectReply = true,
  }) async {
    if (silent) throw Exception('no answer');
    if (command.startsWith('set ')) {
      sets.add(command);
      if (reject != null && command.startsWith(reject!)) return 'Error';
      return '> saved (reboot to apply)';
    }
    return switch (command) {
      'get wifi.enabled' => '> $enabled',
      'get wifi.ssid' => '> ${ssid.isEmpty ? '(not set)' : ssid}',
      'get wifi.status' => inNetwork ? '> connected' : '> disconnected',
      'get wifi.ip' => inNetwork ? '> 192.168.1.5' : '> (not connected)',
      _ => throw StateError('unexpected $command'),
    };
  }

  void update(VoidCallback change) {
    change();
    notifyListeners();
  }
}

Future<void> _pump(WidgetTester tester, _FakeRadio radio) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: radio,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: WifiSettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _save => find.widgetWithText(TextButton, _l10n.common_save);
Finder get _ssid => find.byType(TextField).first;
Finder get _password => find.byType(TextField).last;

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(_save);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows what the radio has, without its password', (tester) async {
    await _pump(tester, _FakeRadio());
    expect(find.text('Harbour'), findsOneWidget);
    expect(
      find.text(_l10n.wifi_connectedAs('192.168.1.5:5000')),
      findsOneWidget,
    );
    expect(tester.widget<TextField>(_password).obscureText, isTrue);
    expect(tester.widget<TextField>(_password).controller!.text, isEmpty);
    expect(find.text(_l10n.wifi_passwordKeep), findsOneWidget);
    expect(_save, findsNothing);
  });

  testWidgets('a new network sends its password too, even an empty one', (
    tester,
  ) async {
    final radio = _FakeRadio();
    await _pump(tester, radio);
    await tester.enterText(_ssid, 'Boat net');
    await tester.pump();
    expect(find.text(_l10n.wifi_passwordNew), findsOneWidget);
    await _tapSave(tester);
    expect(radio.sets, ['set wifi.ssid Boat net', 'set wifi.pwd ']);
    expect(find.byType(RebootToApplyCard), findsOneWidget);
    expect(_save, findsNothing);
  });

  testWidgets('only what changed is sent', (tester) async {
    final radio = _FakeRadio();
    await _pump(tester, radio);
    await tester.enterText(_password, 'correct horse');
    await tester.pump();
    await _tapSave(tester);
    expect(radio.sets, ['set wifi.pwd correct horse']);
    expect(tester.widget<TextField>(_password).controller!.text, isEmpty);

    radio.sets.clear();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await _tapSave(tester);
    expect(radio.sets, ['set wifi.enabled 0']);

    radio.sets.clear();
    await tester.enterText(_ssid, '');
    await tester.pump();
    expect(find.text(_l10n.wifi_networkForget), findsOneWidget);
    await _tapSave(tester);
    expect(radio.sets, ['set wifi.clear']);
  });

  testWidgets('values the radio would cut off cannot be saved', (tester) async {
    await _pump(tester, _FakeRadio());
    bool canSave() => tester.widget<TextButton>(_save).onPressed != null;
    await tester.enterText(_ssid, 'ž' * 17);
    await tester.pump();
    expect(canSave(), isFalse);
    await tester.enterText(_ssid, 'ž' * 16);
    await tester.pump();
    expect(canSave(), isTrue);
    await tester.enterText(_password, 'x' * 64);
    await tester.pump();
    expect(canSave(), isFalse);
  });

  testWidgets('a rejected save keeps the edits and does not show them', (
    tester,
  ) async {
    final radio = _FakeRadio()..reject = 'set wifi.pwd';
    await _pump(tester, radio);
    await tester.enterText(_password, 'correct horse');
    await tester.pump();
    await _tapSave(tester);
    expect(find.text(_l10n.wifi_saveRejected), findsOneWidget);
    expect(_save, findsOneWidget);
    expect(find.byType(RebootToApplyCard), findsNothing);
  });

  testWidgets('turning Wi-Fi off over Wi-Fi asks first', (tester) async {
    // The progress bar moves behind the dialog, so nothing settles.
    Future<void> openDialog() async {
      await tester.tap(_save);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    final radio = _FakeRadio()..overTcp = true;
    await _pump(tester, radio);
    expect(find.text(_l10n.wifi_overWifiWarning), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await openDialog();
    expect(find.text(_l10n.wifi_turnOffMessage), findsOneWidget);
    await tester.tap(find.text(_l10n.common_cancel));
    await tester.pumpAndSettle();
    expect(radio.sets, isEmpty);

    await openDialog();
    await tester.tap(find.widgetWithText(FilledButton, _l10n.common_save));
    await tester.pumpAndSettle();
    expect(radio.sets, ['set wifi.enabled 0']);
  });

  testWidgets('a reconnect updates the status and keeps edits', (tester) async {
    final radio = _FakeRadio()..inNetwork = false;
    await _pump(tester, radio);
    expect(find.text(_l10n.wifi_notConnected), findsOneWidget);
    await tester.enterText(_ssid, 'Boat net');
    radio.update(() => radio.connected = false);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(_save).onPressed, isNull);

    radio.update(() {
      radio.connected = true;
      radio.inNetwork = true;
    });
    await tester.pumpAndSettle();
    expect(
      find.text(_l10n.wifi_connectedAs('192.168.1.5:5000')),
      findsOneWidget,
    );
    expect(find.text('Boat net'), findsOneWidget);
  });

  testWidgets('a radio that does not answer can be asked again', (
    tester,
  ) async {
    final radio = _FakeRadio()..silent = true;
    await _pump(tester, radio);
    expect(find.text(_l10n.wifi_loadFailed), findsOneWidget);
    radio.silent = false;
    await tester.tap(
      find.descendant(
        of: find.byType(ErrorRetryCard),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Harbour'), findsOneWidget);
  });
}
