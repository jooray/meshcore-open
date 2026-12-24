import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/widgets/companion_setting_tile.dart';

class _FakeRadio extends MeshCoreConnector {
  bool connected = true;
  bool cli = true;
  String reply = '> 1';
  final List<String> commands = [];

  @override
  bool get isConnected => connected;
  @override
  bool get supportsCompanionCli => cli;
  @override
  String get selfPublicKeyHex => 'ab' * 32;

  @override
  Future<String> runCompanionCliCommand(
    String command, {
    bool expectReply = true,
  }) async {
    commands.add(command);
    return reply;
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
      child: MaterialApp(
        home: Scaffold(
          body: CompanionSettingTile(
            name: 'some.thing',
            builder: (_, value, _) => Text('value $value'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a value starts with an arrow, anything else is an error', () {
    expect(companionSettingValue('> on'), 'on');
    expect(companionSettingValue('> My network '), 'My network');
    expect(companionSettingValue('Unknown command'), isNull);
    expect(companionSettingValue('OK'), isNull);
    expect(companionSettingValue(''), isNull);
  });

  testWidgets('shown once the radio has the setting, asked per connection', (
    tester,
  ) async {
    final radio = _FakeRadio();
    await _pump(tester, radio);
    expect(radio.commands, ['get some.thing']);
    expect(find.text('value 1'), findsOneWidget);

    radio.update(() => radio.connected = false);
    await tester.pumpAndSettle();
    expect(find.text('value 1'), findsNothing);

    radio.update(() {
      radio.connected = true;
      radio.reply = '> 0';
    });
    await tester.pumpAndSettle();
    expect(find.text('value 0'), findsOneWidget);
    expect(radio.commands, hasLength(2));
  });

  testWidgets('hidden when the firmware does not know it', (tester) async {
    final radio = _FakeRadio()..reply = 'Unknown command';
    await _pump(tester, radio);
    expect(radio.commands, hasLength(1));
    expect(find.textContaining('value'), findsNothing);
  });

  testWidgets('older firmware is not asked', (tester) async {
    final radio = _FakeRadio()..cli = false;
    await _pump(tester, radio);
    expect(radio.commands, isEmpty);
    expect(find.textContaining('value'), findsNothing);
  });
}
