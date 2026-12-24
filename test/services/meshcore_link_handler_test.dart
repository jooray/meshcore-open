import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/l10n/app_localizations_en.dart';
import 'package:meshcore_open/models/channel.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/services/meshcore_link_handler.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:meshcore_open/theme/mesh_theme.dart';
import 'package:meshcore_open/utils/contact_qr.dart';
import 'package:meshcore_open/utils/meshcore_link.dart';

final _l10n = AppLocalizationsEn();
final _channelLink = 'meshcore://channel/add?name=Hiking&secret=${'ab' * 16}';
final _contactLink = buildContactQrLink(
  name: 'Jane',
  publicKeyHex: 'cd' * 32,
  type: advTypeRepeater,
);

class _FakeConnector extends MeshCoreConnector {
  bool linkUp = true;
  bool synced = true;
  final added = <Channel>[];
  final cards = <ScannedContact>[];
  Contact? known;

  void change({bool? linkUp, bool? synced}) {
    this.linkUp = linkUp ?? this.linkUp;
    this.synced = synced ?? this.synced;
    notifyListeners();
  }

  @override
  bool get isConnected => linkUp;
  @override
  bool get hasLoadedChannels => synced;
  @override
  bool get isSyncingChannels => !synced;
  @override
  bool get isLoadingContacts => !synced;
  @override
  List<Channel> get channels => added;
  @override
  Contact? getContactByPubKeyHex(String contactPubKeyHex) =>
      known?.publicKeyHex == contactPubKeyHex ? known : null;

  @override
  Future<void> setChannel(int index, String name, Uint8List psk) async {
    added.add(Channel(index: index, name: name, psk: psk));
  }

  @override
  Future<void> addContactFromCard(ScannedContact card) async {
    cards.add(card);
  }
}

late _FakeConnector _connector;
late StreamController<String> _links;
late GlobalKey<NavigatorState> _navigatorKey;

/// [early] arrives before the first screen, like the link that starts the app.
Future<void> _pumpApp(WidgetTester tester, {String? early}) async {
  _connector = _FakeConnector();
  _links = StreamController<String>();
  _navigatorKey = GlobalKey<NavigatorState>();
  final handler = MeshCoreLinkHandler(
    navigatorKey: _navigatorKey,
    connector: _connector,
    links: _links.stream,
  )..attach();
  addTearDown(() {
    handler.dispose();
    _connector.dispose();
  });
  if (early != null) {
    _links.add(early);
    await tester.idle();
  }
  await tester.pumpWidget(
    ChangeNotifierProvider<MeshCoreConnector>.value(
      value: _connector,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        navigatorObservers: [handler.routeObserver],
        theme: MeshTheme.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('home')),
      ),
    ),
  );
  await _settle(tester);
}

// A waiting sheet shows a spinner that never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _send(WidgetTester tester, String link) async {
  _links.add(link);
  await _settle(tester);
}

/// The signature check needs real time between frames.
Future<void> _sendAdvert(WidgetTester tester, String link) async {
  _links.add(link);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}

Finder get _channelSheet => find.text(_l10n.channels_joinChannelTitle);
Finder get _contactSheet => find.text(_l10n.link_addContactConfirm);

Future<String> _advertLink({bool tampered = false}) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(List.filled(32, 7));
  final publicKey = (await keyPair.extractPublicKey()).bytes;
  const timestamp = [1, 2, 3, 4];
  final appData = [0x80 | advTypeRoom, ...'Hut'.codeUnits];
  final signature = await Ed25519().sign([
    ...publicKey,
    ...timestamp,
    ...appData,
  ], keyPair: keyPair);
  if (tampered) appData.last ^= 1;
  final packet = [
    payloadTypeADVERT << 2 | 1,
    0,
    ...publicKey,
    ...timestamp,
    ...signature.bytes,
    ...appData,
  ];
  return 'meshcore://${pubKeyToHex(Uint8List.fromList(packet))}';
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
  });

  group('parseMeshCoreLink', () {
    test('reads channel and contact links', () {
      expect(parseMeshCoreLink(_channelLink)!.channel!.name, 'Hiking');
      expect(parseMeshCoreLink(_contactLink)!.contact!.name, 'Jane');
      expect(
        parseMeshCoreLink('MESHCORE://${'AB' * 120}')!.contact!.isAdvertPacket,
        isTrue,
      );
    });

    test('rejects malformed and oversized links', () {
      for (final link in [
        '',
        'meshcore:',
        'meshcore://',
        'meshcore://zz',
        'meshcore://%',
        'meshcore://[',
        'meshcore://channel/add',
        'meshcore://channel/add?name=%FF&secret=${'ab' * 16}',
        'meshcore://contact/add?name=%FF&public_key=${'ab' * 32}',
        'meshcore://contact/add?name=%zz&public_key=ab',
        'meshcore://settings/reset',
        'https://channel/add?name=a&secret=${'ab' * 16}',
        'meshcore://channel/add?name=${'a' * 3000}&secret=${'ab' * 16}',
        'meshcore://${'ab' * 5000}',
      ]) {
        expect(parseMeshCoreLink(link), isNull, reason: link);
      }
    });
  });

  testWidgets('the link that starts the app asks before adding', (
    tester,
  ) async {
    await _pumpApp(tester, early: _channelLink);

    expect(_channelSheet, findsOneWidget);
    expect(find.text(_l10n.link_trustHint), findsOneWidget);
    expect(_connector.added, isEmpty);

    await tester.tap(find.text(_l10n.common_add));
    await _settle(tester);
    expect(_connector.added.single.name, 'Hiking');
    expect(find.text(_l10n.channels_channelAdded('Hiking')), findsOneWidget);
  });

  testWidgets('cancelling adds nothing', (tester) async {
    await _pumpApp(tester);
    await _send(tester, _contactLink);
    expect(find.text('Jane'), findsOneWidget);
    expect(find.text(_l10n.contact_typeRepeater), findsOneWidget);

    await tester.tap(find.text(_l10n.common_cancel));
    await _settle(tester);
    expect(_contactSheet, findsNothing);
    expect(_connector.cards, isEmpty);
  });

  testWidgets('Add waits for the channel sync', (tester) async {
    await _pumpApp(tester);
    _connector.change(synced: false);
    await _send(tester, _channelLink);
    expect(find.text(_l10n.link_waitingForRadio), findsOneWidget);
    expect(find.text(_l10n.common_add), findsNothing);

    _connector.change(synced: true);
    await _settle(tester);
    await tester.tap(find.text(_l10n.common_add));
    await _settle(tester);
    expect(_connector.added, hasLength(1));
  });

  testWidgets('Connect keeps the link until the radio is ready', (
    tester,
  ) async {
    await _pumpApp(tester);
    _connector.change(linkUp: false, synced: false);
    await _send(tester, _channelLink);
    expect(find.text(_l10n.link_connectToAdd), findsOneWidget);
    await tester.tap(find.text(_l10n.common_connect));
    await _settle(tester);
    expect(_channelSheet, findsNothing);

    _connector.change(linkUp: true);
    await _settle(tester);
    expect(_channelSheet, findsNothing);

    _connector.change(synced: true);
    await _settle(tester);
    expect(_channelSheet, findsOneWidget);
    expect(_connector.added, isEmpty);
  });

  testWidgets('a link waits for an open dialog, and the newest one wins', (
    tester,
  ) async {
    await _pumpApp(tester);
    unawaited(
      showDialog<void>(
        context: _navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(title: Text('busy')),
      ),
    );
    await _settle(tester);
    await _send(tester, _channelLink);
    await _send(tester, _contactLink);
    expect(find.text('busy'), findsOneWidget);
    expect(_channelSheet, findsNothing);
    expect(_contactSheet, findsNothing);

    _navigatorKey.currentState!.pop();
    await _settle(tester);
    expect(_contactSheet, findsOneWidget);
    expect(_channelSheet, findsNothing);
  });

  testWidgets('a bad link shows a message, other schemes nothing', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _send(tester, 'https://example.com/');
    expect(find.text(_l10n.link_invalid), findsNothing);

    await _send(tester, 'meshcore://channel/add?name=x');
    expect(find.text(_l10n.link_invalid), findsOneWidget);
  });

  testWidgets('a link cannot change a contact the user already has', (
    tester,
  ) async {
    await _pumpApp(tester);
    _connector.known = Contact(
      publicKey: Uint8List.fromList(List.filled(32, 0xcd)),
      name: 'Real Jane',
      type: advTypeChat,
      pathLength: -1,
      path: Uint8List(0),
      lastSeen: DateTime(2026),
    );
    await _send(tester, _contactLink);
    expect(_contactSheet, findsNothing);
    expect(find.text(_l10n.link_contactExists('Real Jane')), findsOneWidget);
  });

  testWidgets('an advert link shows the signed name; a forged one does not', (
    tester,
  ) async {
    await _pumpApp(tester);
    final forged = await tester.runAsync(() => _advertLink(tampered: true));
    await _sendAdvert(tester, forged!);
    expect(find.text(_l10n.link_invalid), findsOneWidget);

    final link = await tester.runAsync(_advertLink);
    await _sendAdvert(tester, link!);
    expect(find.text('Hut'), findsOneWidget);
    expect(find.text(_l10n.contact_typeRoom), findsOneWidget);
    await tester.tap(find.text(_l10n.common_add));
    await _settle(tester);
    expect(_connector.cards.single.isAdvertPacket, isTrue);
  });
}
