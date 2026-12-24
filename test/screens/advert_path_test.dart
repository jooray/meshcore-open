import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/connector/pending_command_replies.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/screens/advert_path_screen.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
final _key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
const _heard = 1700000000;

Uint8List _reply(int pathLen, List<int> path) {
  final time = ByteData(4)..setUint32(0, _heard, Endian.little);
  return Uint8List.fromList([
    respCodeAdvertPath,
    ...time.buffer.asUint8List(),
    pathLen,
    ...path,
  ]);
}

Contact _contact(int first, int second, String name) => Contact(
  publicKey: Uint8List.fromList([first, second, ...List.filled(30, 9)]),
  name: name,
  type: advTypeRepeater,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime.fromMillisecondsSinceEpoch(_heard * 1000),
);

/// A connected radio that answers CMD_GET_ADVERT_PATH through [answer].
class _Connector extends MeshCoreConnector {
  bool supported = true;
  void Function(_Connector radio)? answer;
  final List<Uint8List> sent = [];

  @override
  bool get isConnected => true;

  @override
  bool get supportsAdvertPath => supported;

  @override
  List<Contact> get allContacts => [
    _contact(0xAB, 0x01, 'Hilltop'),
    _contact(0xCD, 0x02, 'Valley'),
  ];

  @override
  Future<void> sendFrame(
    Uint8List data, {
    String? channelSendQueueId,
    bool expectsGenericAck = false,
    bool waitForGenericAck = false,
  }) async {
    sent.add(data);
    answer?.call(this);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('frames', () {
    test('request holds a reserved byte and the full key', () {
      expect(buildGetAdvertPathFrame(_key), [42, 0, ..._key]);
      expect(() => buildGetAdvertPathFrame(Uint8List(6)), throwsArgumentError);
      expect(
        replyCodeForCommand(buildGetAdvertPathFrame(_key)),
        respCodeAdvertPath,
      );
    });

    test('path length is packed', () {
      final path = parseAdvertPathFrame(_reply(0x42, [0xAB, 1, 0xCD, 2]))!;
      expect(path.hashWidth, 2);
      expect(path.hopCount, 2);
      expect(path.path, [0xAB, 1, 0xCD, 2]);
      expect(path.receivedAt.millisecondsSinceEpoch, _heard * 1000);

      final direct = parseAdvertPathFrame(_reply(0, []))!;
      expect(direct.hopCount, 0);
    });

    test('invalid frames are rejected', () {
      expect(parseAdvertPathFrame(_reply(3, [1, 2])), isNull);
      expect(parseAdvertPathFrame(_reply(0xC1, List.filled(4, 1))), isNull);
      expect(parseAdvertPathFrame(_reply(0x7F, List.filled(126, 1))), isNull);
      expect(parseAdvertPathFrame(Uint8List.fromList([22, 0, 0])), isNull);
      expect(parseAdvertPathFrame(Uint8List(8)), isNull);
    });
  });

  group('getAdvertPath', () {
    Future<_Connector> connect(void Function(_Connector) answer) async {
      SharedPreferences.setMockInitialValues({});
      PrefsManager.reset();
      await PrefsManager.initialize();
      final connector = _Connector()..answer = answer;
      addTearDown(connector.dispose);
      return connector;
    }

    test('takes the reply to this request, not a late older one', () async {
      final connector = await connect((radio) {
        radio.handleFrameForTest(_reply(1, [0x11]));
        radio.handleFrameForTest(_reply(1, [0xAB]));
      });
      final path = await connector.getAdvertPath(_key);
      expect(path!.path, [0xAB]);
    });

    test('is null when the radio has no record', () async {
      final connector = await connect(
        (_) => throw const FirmwareCommandException(2),
      );
      expect(await connector.getAdvertPath(_key), isNull);
    });

    test('throws on other errors and on a malformed reply', () async {
      final rejected = await connect(
        (_) => throw const FirmwareCommandException(1),
      );
      await expectLater(
        rejected.getAdvertPath(_key),
        throwsA(isA<FirmwareCommandException>()),
      );
      final malformed = await connect(
        (radio) => radio.handleFrameForTest(_reply(5, [1])),
      );
      await expectLater(malformed.getAdvertPath(_key), throwsFormatException);
    });
  });

  group('screen', () {
    Future<_Connector> pumpScreen(
      WidgetTester tester,
      void Function(_Connector) answer, {
      bool supported = true,
    }) async {
      SharedPreferences.setMockInitialValues({});
      PrefsManager.reset();
      await PrefsManager.initialize();
      final connector = _Connector()
        ..answer = answer
        ..supported = supported;
      addTearDown(connector.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
            ChangeNotifierProvider.value(value: AppSettingsService()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AdvertPathScreen(contact: _contact(0x77, 7, 'Far node')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return connector;
    }

    testWidgets('names the hops from the node towards the radio', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        (radio) => radio.handleFrameForTest(_reply(2, [0xAB, 0xCD])),
      );
      expect(find.text(_l10n.advertPath_title), findsOneWidget);
      expect(find.text('Far node'), findsOneWidget);
      final first = tester.getTopLeft(find.textContaining('Hilltop')).dy;
      final second = tester.getTopLeft(find.textContaining('Valley')).dy;
      expect(first, lessThan(second));
    });

    testWidgets('says when the advert was heard directly', (tester) async {
      await pumpScreen(
        tester,
        (radio) => radio.handleFrameForTest(_reply(0, [])),
      );
      expect(find.text(_l10n.advertPath_direct), findsOneWidget);
    });

    testWidgets('says when the radio has no record', (tester) async {
      await pumpScreen(tester, (_) => throw const FirmwareCommandException(2));
      expect(find.text(_l10n.advertPath_notFound), findsOneWidget);
      expect(find.text(_l10n.advertPath_notFoundHint), findsOneWidget);
    });

    testWidgets('old firmware is not asked', (tester) async {
      final connector = await pumpScreen(tester, (_) {}, supported: false);
      expect(
        find.text(_l10n.settings_requiresFirmware('v1.7.1')),
        findsOneWidget,
      );
      expect(connector.sent, isEmpty);
    });

    testWidgets('a failed request can be retried', (tester) async {
      final connector = await pumpScreen(
        tester,
        (_) => throw TimeoutException('no answer'),
      );
      expect(find.text(_l10n.advertPath_failed), findsOneWidget);
      connector.answer = (radio) => radio.handleFrameForTest(_reply(1, [0xAB]));
      await tester.tap(find.text(_l10n.common_retry));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hilltop'), findsOneWidget);
    });
  });
}
