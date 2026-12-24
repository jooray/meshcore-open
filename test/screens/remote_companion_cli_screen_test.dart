import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/models/path_selection.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/screens/remote_companion_cli_screen.dart';
import 'package:provider/provider.dart';

final _alice = Contact(
  publicKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
  name: 'Alice',
  type: advTypeChat,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026),
);

class _FakeConnector extends MeshCoreConnector {
  _FakeConnector({this.connected = true, this.supported = true});

  final bool connected;
  final bool supported;
  final StreamController<Uint8List> frames =
      StreamController<Uint8List>.broadcast(sync: true);
  final List<Uint8List> sent = [];

  @override
  bool get isConnected => connected;

  @override
  bool get supportsRemoteCompanionCli => supported;

  @override
  Stream<Uint8List> get receivedFrames => frames.stream;

  @override
  Future<PathSelection> preparePathForContactSend(Contact contact) async =>
      const PathSelection(pathBytes: [], hopCount: 0, useFlood: false);

  @override
  int calculateTimeout({
    required int pathLength,
    int messageBytes = 100,
    String? contactKey,
    int? deviceTimeoutMs,
  }) => 5000;

  @override
  Future<void> sendFrame(
    Uint8List data, {
    String? channelSendQueueId,
    bool expectsGenericAck = false,
    bool waitForGenericAck = false,
  }) async => sent.add(data);

  /// The text of the last command, with its "XX|" tag.
  String get lastCommand =>
      String.fromCharCodes(sent.last.sublist(13, sent.last.length - 1));

  void receive(String text, {int type = txtTypeCliData, Uint8List? from}) =>
      frames.add(
        ReviewFrames.contactMessage(
          senderPublicKey: from ?? _alice.publicKey,
          text: text,
          timestampSecs: 1750000000,
        )..[11] = type,
      );
}

Future<void> _pump(WidgetTester tester, _FakeConnector connector) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: connector,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RemoteCompanionCliScreen(contact: _alice),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('shows only the tagged CLI answer of this contact', (
    tester,
  ) async {
    final connector = _FakeConnector();
    await _pump(tester, connector);
    await tester.tap(find.text('ver'));
    await tester.pump();
    expect(connector.sent.single[1], txtTypeCliCommand);
    final tag = connector.lastCommand.substring(0, 3);
    expect(connector.lastCommand, '${tag}ver');

    connector.receive('${tag}chat text', type: txtTypePlain);
    connector.receive('${tag}a denied command', type: txtTypeCliCommand);
    connector.receive('untagged');
    connector.receive('${tag}stranger', from: Uint8List(32));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    connector.receive('${tag}v1.18.0');
    await tester.pump();
    await tester.pump();
    expect(find.text('v1.18.0'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('chat text'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('silence is explained and the command is not repeated', (
    tester,
  ) async {
    final connector = _FakeConnector();
    await _pump(tester, connector);
    await tester.enterText(find.byType(TextField), 'set tx 20');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(connector.sent, hasLength(1));
    expect(
      find.textContaining('may not allow you to run commands'),
      findsOneWidget,
    );
  });

  testWidgets('a power command is confirmed first', (tester) async {
    final connector = _FakeConnector();
    await _pump(tester, connector);
    await tester.enterText(find.byType(TextField), 'poweroff');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(connector.sent, isEmpty);

    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'poweroff'));
    await tester.pumpAndSettle();
    expect(connector.lastCommand, 'poweroff');
    expect(connector.sent.single[1], txtTypeCliCommand);
  });

  testWidgets('nothing can be sent offline or on old firmware', (tester) async {
    for (final connector in [
      _FakeConnector(connected: false),
      _FakeConnector(supported: false),
    ]) {
      await _pump(tester, connector);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      await tester.tap(find.text('ver'), warnIfMissed: false);
      await tester.pump();
      expect(connector.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
