import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/widgets/path_discovery_card.dart';
import 'package:provider/provider.dart';

Contact _contact(int seed, String name, {int type = advTypeChat}) => Contact(
  publicKey: Uint8List.fromList(List.generate(32, (i) => seed + i)),
  name: name,
  type: type,
  pathLength: -1,
  path: Uint8List(0),
  lastSeen: DateTime(2026),
);

final _alice = _contact(0x10, 'Alice');

class _FakeConnector extends MeshCoreConnector {
  _FakeConnector({this.connected = true, this.verCode = 14});

  final bool connected;
  final int verCode;
  int requests = 0;
  final Completer<PathDiscoveryResponse?> answer = Completer();

  @override
  bool get isConnected => connected;

  @override
  bool get supportsPathDiscovery => verCode >= 7;

  @override
  List<Contact> get allContacts => [
    _alice,
    _contact(0xA0, 'Hilltop', type: advTypeRepeater),
  ];

  @override
  Future<PathDiscoveryResponse?> discoverContactPath(
    Contact contact, {
    void Function(Duration timeout)? onSent,
  }) {
    requests++;
    onSent?.call(const Duration(seconds: 20));
    return answer.future;
  }
}

Future<List<Uint8List>> _pump(
  WidgetTester tester,
  _FakeConnector connector, {
  Contact? contact,
  double textScale = 1,
}) async {
  final used = <Uint8List>[];
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: connector,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PathDiscoveryCard(
              connector: connector,
              contact: contact ?? _alice,
              onUsePath: (bytes) async => used.add(bytes),
            ),
          ),
        ),
      ),
    ),
  );
  return used;
}

PathDiscoveryResponse _response() => PathDiscoveryResponse(
  publicKeyPrefix: _alice.publicKey.sublist(0, 6),
  outbound: DiscoveredPath(
    bytes: Uint8List.fromList([0xA0]),
    hopCount: 1,
    hashWidth: 1,
  ),
  inbound: DiscoveredPath(
    bytes: Uint8List.fromList([0xEE, 0xA0]),
    hopCount: 2,
    hashWidth: 1,
  ),
);

void main() {
  testWidgets('sends only on tap, then shows both paths and uses one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final connector = _FakeConnector();
    final used = await _pump(tester, connector, textScale: 2);
    expect(connector.requests, 0);

    await tester.tap(find.text('Find path'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Waiting up to 20 s for an answer'), findsOneWidget);
    await tester.tap(find.text('Find path'));
    expect(connector.requests, 1);

    connector.answer.complete(_response());
    await tester.pumpAndSettle();
    expect(find.text('Hilltop'), findsOneWidget);
    expect(find.text('EE \u2192 Hilltop'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Use this path'));
    await tester.tap(find.text('Use this path'));
    await tester.pumpAndSettle();
    expect(used.single, [0xA0]);
  });

  testWidgets('no answer is not reported as unreachable', (tester) async {
    final connector = _FakeConnector();
    await _pump(tester, connector);
    await tester.tap(find.text('Find path'));
    connector.answer.complete(null);
    await tester.pumpAndSettle();
    expect(
      find.text('No answer from Alice. It may still be reachable.'),
      findsOneWidget,
    );
    expect(find.text('Use this path'), findsNothing);
  });

  testWidgets('offline or on old firmware the button is off', (tester) async {
    for (final connector in [
      _FakeConnector(connected: false),
      _FakeConnector(verCode: 5),
    ]) {
      await _pump(tester, connector);
      await tester.tap(find.text('Find path'));
      expect(connector.requests, 0);
    }
    expect(find.text('Requires firmware v1.8 or newer'), findsOneWidget);
  });

  testWidgets('a repeater card says a login is needed', (tester) async {
    await _pump(
      tester,
      _FakeConnector(),
      contact: _contact(0xA0, 'Hilltop', type: advTypeRepeater),
    );
    expect(find.textContaining('after you have logged in'), findsOneWidget);
  });
}
