import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/screens/discovery_screen.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/storage/contact_discovery_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
const _t1 = 1700000000;
const _t2 = _t1 + 3600;

final _algo = Ed25519();
late SimpleKeyPair _keys;
late List<int> _pub;

/// PUSH_CODE_LOG_RX_DATA with the node's signed flood advert, received over
/// [path] with the packed [pathLen] byte.
Future<List<int>> _advert(int timestamp, int pathLen, List<int> path) async {
  final ts = ByteData(4)..setUint32(0, timestamp, Endian.little);
  final signed = [..._pub, ...ts.buffer.asUint8List()];
  final appData = [0x80 | advTypeRepeater, ...'Rpt'.codeUnits];
  final sig = await _algo.sign([...signed, ...appData], keyPair: _keys);
  return [
    pushCodeLogRxData,
    0, // snr
    0, // rssi
    (payloadTypeADVERT << 2) | 0x01, // flood
    pathLen,
    ...path,
    ...signed,
    ...sig.bytes,
    ...appData,
  ];
}

/// PUSH_CODE_NEW_ADVERT: the radio's record, which has no hop count.
List<int> _newAdvert(int timestamp) {
  final data = ByteData(1 + 32 + 3 + 64 + 32 + 4 + 12);
  final bytes = data.buffer.asUint8List();
  bytes[0] = pushCodeNewAdvert;
  bytes.setRange(1, 33, _pub);
  bytes[33] = advTypeRepeater;
  bytes[35] = 0xFF; // path unknown
  bytes.setRange(100, 103, 'Rpt'.codeUnits);
  data.setUint32(132, timestamp, Endian.little);
  return bytes;
}

Contact _contact(int id, String name, int? hops, int lastSeen) => Contact(
  publicKey: Uint8List.fromList(List.filled(32, id)),
  name: name,
  type: advTypeRepeater,
  pathLength: -1,
  path: Uint8List(0),
  lastSeen: DateTime.fromMillisecondsSinceEpoch(lastSeen * 1000),
  isActive: false,
  advertHops: hops,
);

class _Connector extends MeshCoreConnector {
  @override
  List<Contact> discoveredContacts = [
    _contact(1, 'Far', 12, _t2),
    _contact(2, 'Unknown', null, _t2),
    _contact(3, 'Near', 0, _t1),
    _contact(4, 'Two old', 2, _t1),
    _contact(5, 'Two new', 2, _t2),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _keys = await _algo.newKeyPairFromSeed(List<int>.filled(32, 48));
    _pub = (await _keys.extractPublicKey()).bytes;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
  });

  group('advert hop count', () {
    Future<MeshCoreConnector> hear(List<List<int>> frames) async {
      final connector = MeshCoreConnector();
      addTearDown(connector.dispose);
      for (final frame in frames) {
        connector.handleFrameForTest(frame);
        // The advert is applied once its signature has been checked.
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      return connector;
    }

    test('is decoded from the packed path length', () async {
      // 0x42: two hops of two bytes, not 66 hops.
      final connector = await hear([
        await _advert(_t1, 0x42, [1, 2, 3, 4]),
      ]);
      expect(connector.discoveredContacts.single.advertHops, 2);
    });

    test('is 0 when heard directly', () async {
      final connector = await hear([await _advert(_t1, 0, [])]);
      final contact = connector.discoveredContacts.single;
      expect(contact.advertHops, 0);
      expect(contact.pathLength, -1, reason: 'the send route stays unknown');
    });

    test('survives the contact frame of the same advert', () async {
      final connector = await hear([
        await _advert(_t1, 3, [1, 2, 3]),
        _newAdvert(_t1),
      ]);
      expect(connector.discoveredContacts.single.advertHops, 3);
    });

    test('keeps the shortest way of one advert, not of an older one', () async {
      final connector = await hear([
        await _advert(_t1, 1, [1]),
        await _advert(_t2, 4, [1, 2, 3, 4]),
        await _advert(_t2, 2, [5, 6]),
        await _advert(_t2, 5, [1, 2, 3, 4, 5]),
      ]);
      expect(connector.discoveredContacts.single.advertHops, 2);
    });

    test('is unknown after an advert only the radio reported', () async {
      final connector = await hear([
        await _advert(_t1, 1, [1]),
        _newAdvert(_t2),
      ]);
      expect(connector.discoveredContacts.single.advertHops, isNull);
    });

    test('packets with an invalid path length are dropped', () async {
      final connector = await hear([
        await _advert(_t1, 0xFF, []),
        await _advert(_t1, 0xC1, [1, 2, 3, 4]),
        await _advert(_t1, 0x7F, List.filled(126, 1)),
      ]);
      expect(connector.discoveredContacts, isEmpty);
    });
  });

  test('hop count is stored but not exported', () async {
    final store = ContactDiscoveryStore()..setPublicKeyHex = 'ab' * 32;
    await store.saveContacts([
      _contact(1, 'Far', 12, _t1),
      _contact(2, 'Unknown', null, _t1),
    ]);
    final loaded = await store.loadContacts();
    expect(loaded.map((c) => c.advertHops), [12, null]);
    final exported = jsonDecode(store.exportContactsJson(loaded)) as List;
    expect((exported.first as Map).containsKey('advertHops'), isFalse);
  });

  testWidgets('sorts by fewest hops, unknown last', (tester) async {
    final connector = _Connector();
    addTearDown(connector.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
          ChangeNotifierProvider.value(value: AppSettingsService()),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DiscoveryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(_l10n.listFilter_tooltip));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(_l10n.listFilter_fewestHops),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    const names = ['Near', 'Two new', 'Two old', 'Far', 'Unknown'];
    final tops = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
    expect(tops, [...tops]..sort());
    expect(
      find.textContaining('· ${_l10n.chat_hopsCount(12)} ·'),
      findsOneWidget,
    );
    expect(
      find.textContaining('· ${_l10n.chat_hopsCount(2)} ·'),
      findsNWidgets(2),
    );
    expect(find.textContaining(_l10n.chat_direct), findsOneWidget);
  });
}
