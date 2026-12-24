import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/widgets/node_scan_sheet.dart';
import 'package:provider/provider.dart';

class _FakeConnector extends MeshCoreConnector {
  _FakeConnector({this.unsavedSupported = true});

  final bool unsavedSupported;
  final StreamController<Uint8List> frames =
      StreamController<Uint8List>.broadcast(sync: true);
  final List<int> requests = [];
  final List<Contact> added = [];

  /// Answer text by request type; a missing one is refused.
  Map<int, String> answers = {};

  @override
  bool get isConnected => true;

  @override
  bool get supportsAnonRequestToUnsaved => unsavedSupported;

  @override
  Stream<Uint8List> get receivedFrames => frames.stream;

  @override
  Stream<NodeDiscoverResponse> discoverNearbyNodes({
    int typeMask = nodeDiscoverScanTypeMask,
    Duration timeout = const Duration(seconds: 12),
  }) => Stream.fromIterable([
    for (final (type, seed) in [(advTypeRepeater, 1), (advTypeSensor, 0x40)])
      NodeDiscoverResponse(
        nodeType: type,
        tag: 1,
        snr: 5,
        remoteSnr: 4,
        rssi: -70,
        publicKey: Uint8List.fromList(List.generate(32, (i) => seed + i)),
      ),
  ]);

  @override
  Future<bool> importDiscoveredContact(Contact contact) async {
    added.add(contact);
    return true;
  }

  @override
  Future<void> sendFrame(
    Uint8List data, {
    String? channelSendQueueId,
    bool expectsGenericAck = false,
    bool waitForGenericAck = false,
  }) async {
    requests.add(data[33]);
    final text = answers[data[33]];
    if (text == null) {
      frames.add(Uint8List.fromList([respCodeErr, 2]));
      return;
    }
    frames
      ..add(Uint8List.fromList([respCodeSent, 0, 7, 0, 0, 0, 1, 0, 0, 0]))
      ..add(
        Uint8List.fromList([
          pushCodeBinaryResponse,
          0,
          ...[7, 0, 0, 0],
          ...[0, 0, 0, 0],
          ...utf8.encode(text),
        ]),
      );
  }
}

Future<void> _pump(WidgetTester tester, _FakeConnector connector) async {
  tester.view.physicalSize = const Size(320, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: connector,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(body: NodeScanSheet(connector: connector)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows name, owner and regions and adds with that name', (
    tester,
  ) async {
    final connector = _FakeConnector()
      ..answers = {
        anonReqTypeOwner: 'Hilltop\nAnn, @ann',
        anonReqTypeRegions: '*,sk,eu',
      };
    await _pump(tester, connector);
    expect(connector.requests, isEmpty);

    // Only the repeater can be asked, not the sensor.
    await tester.tap(find.text('Get name and owner'));
    await tester.pumpAndSettle();
    expect(connector.requests, [anonReqTypeOwner, anonReqTypeRegions]);
    expect(find.text('Hilltop'), findsOneWidget);
    expect(
      find.text('Name: Hilltop\nOwner: Ann, @ann\nRegions: sk, eu'),
      findsOneWidget,
    );
    expect(find.text('Get name and owner'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(Icons.person_add_alt_1).first);
    await tester.pumpAndSettle();
    expect(connector.added.single.name, 'Hilltop');
  });

  testWidgets('no answer sends no second request and can be retried', (
    tester,
  ) async {
    final connector = _FakeConnector();
    await _pump(tester, connector);
    await tester.tap(find.text('Get name and owner'));
    await tester.pumpAndSettle();
    expect(connector.requests, [anonReqTypeOwner]);
    expect(find.textContaining('No answer.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('older firmware offers it only for saved contacts', (
    tester,
  ) async {
    await _pump(tester, _FakeConnector(unsavedSupported: false));
    expect(find.text('Get name and owner'), findsNothing);
  });
}
