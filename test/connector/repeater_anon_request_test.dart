import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/helpers/repeater_anon_request.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/review_mode/review_radio.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

Uint8List _answer(int tag, String text) {
  final data = ByteData(10)
    ..setUint8(0, pushCodeBinaryResponse)
    ..setUint32(2, tag, Endian.little)
    ..setUint32(6, 1750000000, Endian.little);
  return Uint8List.fromList([
    ...data.buffer.asUint8List(),
    ...utf8.encode(text),
  ]);
}

class _AnonRadio extends ReviewRadio {
  _AnonRadio({super.firmwareVerCode = 14})
    : super(
        scheduledMessageInterval: const Duration(hours: 1),
        ackDelay: const Duration(hours: 1),
        replyDelay: const Duration(hours: 1),
      );

  final List<Uint8List> sent = [];
  void Function(Uint8List frame)? onAnonRequest;
  bool listNoContacts = false;
  String? deletedKey;

  @override
  void handle(Uint8List frame) {
    sent.add(frame);
    if (frame[0] == cmdSendAnonReq && onAnonRequest != null) {
      onAnonRequest!(frame);
    } else if (frame[0] == cmdGetContacts && listNoContacts) {
      emitForTest(ReviewFrames.contactsStart(0));
      emitForTest(ReviewFrames.endOfContacts(0));
    } else if (frame[0] == cmdGetContactByKey &&
        pubKeyToHex(frame.sublist(1, 33)) == deletedKey) {
      emitForTest(ReviewFrames.err(2));
    } else {
      super.handle(frame);
    }
  }

  Iterable<Uint8List> sentWith(int command) =>
      sent.where((frame) => frame[0] == command);
}

late MeshCoreConnector _connector;

Future<void> _waitFor(bool Function() condition) async {
  final end = DateTime.now().add(const Duration(seconds: 8));
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for condition');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<_AnonRadio> _connect({int verCode = 14}) async {
  final radio = _AnonRadio(firmwareVerCode: verCode);
  _connector.reviewRadioFactoryForTest = () => radio;
  await _connector.connectReview();
  addTearDown(_connector.disconnect);
  await _waitFor(
    () => _connector.channels.isNotEmpty && _connector.contacts.isNotEmpty,
  );
  return radio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parsers', () {
    test('regions keep only plain names', () {
      expect(parseRepeaterRegions(_bytes('*,sk,sk-ba, eu ,Bad!,\x00')), {
        'sk',
        'sk-ba',
        'eu',
      });
      expect(parseRepeaterRegions(Uint8List(0)), isEmpty);
    });

    test('owner answer is the name, then free text', () {
      expect(parseRepeaterOwner(_bytes('Hilltop\nAnn\n@ann\n')), (
        name: 'Hilltop',
        ownerInfo: 'Ann\n@ann',
      ));
      expect(parseRepeaterOwner(_bytes('Hilltop\n')), (
        name: 'Hilltop',
        ownerInfo: '',
      ));
      expect(parseRepeaterOwner(_bytes('Hilltop')), (
        name: 'Hilltop',
        ownerInfo: '',
      ));
    });

    test('owner text is untrusted', () {
      expect(parseRepeaterOwner(Uint8List(0)), isNull);
      expect(parseRepeaterOwner(_bytes('\nno name')), isNull);
      expect(
        parseRepeaterOwner(_bytes('\u202EHill\x07top\nA\u2066b\x00junk')),
        (name: 'Hilltop', ownerInfo: 'Ab'),
      );
      expect(
        parseRepeaterOwner(Uint8List.fromList([0x41, 0xFF, 0xC3, 0x0A, 0x42])),
        (name: 'A', ownerInfo: 'B'),
      );
      // 20 two-byte letters: cut to the 31 bytes a contact name can hold.
      expect(parseRepeaterOwner(_bytes('č' * 20))!.name, 'č' * 15);
    });
  });

  group('request', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      PrefsManager.reset();
      await PrefsManager.initialize();
      _connector = MeshCoreConnector();
      final retryService = MessageRetryService();
      _connector.initialize(
        retryService: retryService,
        pathHistoryService: PathHistoryService(StorageService()),
      );
      addTearDown(() {
        _connector.dispose();
        retryService.dispose();
      });
    });

    final stranger = Contact(
      publicKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      name: '01020304',
      type: advTypeRepeater,
      pathLength: 0,
      path: Uint8List(0),
      lastSeen: DateTime(2026),
    );

    test('asks an unsaved repeater without touching the contacts', () async {
      final radio = await _connect();
      radio.onAnonRequest = (_) {
        radio.emitForTest(
          ReviewFrames.sent(flood: false, ackHash: 7, timeoutMs: 3000),
        );
        radio.emitForTest(_answer(8, 'someone else'));
        radio.emitForTest(_answer(7, 'Hilltop\nAnn'));
      };
      final before = radio.sentWith(cmdAddUpdateContact).length;
      final reply = await requestFromRepeaterWithoutLogin(
        _connector,
        stranger,
        requestType: anonReqTypeOwner,
      );
      expect(utf8.decode(reply!), 'Hilltop\nAnn');
      final request = radio.sentWith(cmdSendAnonReq).single;
      expect(request.sublist(1, 33), stranger.publicKey);
      expect(request[33], 2);
      expect(request, hasLength(35));
      expect(radio.sentWith(cmdAddUpdateContact), hasLength(before));
      expect(radio.sentWith(cmdResetPath), isEmpty);
    });

    test('an SENT of a message in between does not hide the answer', () async {
      final radio = await _connect();
      radio.onAnonRequest = (_) {
        radio.emitForTest(
          ReviewFrames.sent(flood: false, ackHash: 7, timeoutMs: 3000),
        );
        radio.emitForTest(
          ReviewFrames.sent(flood: true, ackHash: 99, timeoutMs: 3000),
        );
        radio.emitForTest(_answer(7, 'sk'));
      };
      final reply = await requestFromRepeaterWithoutLogin(
        _connector,
        stranger,
        requestType: anonReqTypeRegions,
      );
      expect(utf8.decode(reply!), 'sk');
    });

    test('puts a saved repeater\'s path back, also after a refusal', () async {
      final radio = await _connect();
      final saved = _connector.contacts.firstWhere((c) => c.pathLength > 0);
      int? lengthDuringRequest;
      radio.onAnonRequest = (_) {
        lengthDuringRequest = radio.sentWith(cmdAddUpdateContact).last[35];
        radio.emitForTest(ReviewFrames.err(2));
      };
      expect(
        await requestFromRepeaterWithoutLogin(
          _connector,
          saved,
          requestType: anonReqTypeOwner,
        ),
        isNull,
      );
      expect(lengthDuringRequest! & 0x3F, 0);
      final restored = _connector.contacts.firstWhere(
        (c) => c.publicKeyHex == saved.publicKeyHex,
      );
      expect(restored.pathLength, saved.pathLength);
      expect(restored.path, saved.path);
      expect(
        radio.sentWith(cmdAddUpdateContact).last[35] & 0x3F,
        saved.pathLength,
      );
    });

    test('unsaved repeaters need firmware v1.18', () async {
      await _connect(verCode: 13);
      expect(_connector.supportsAnonRequestToUnsaved, isFalse);
      await _connector.disconnect();
      await _connect();
      expect(_connector.supportsAnonRequestToUnsaved, isTrue);
    });

    test('contacts the radio does not list are fetched by key', () async {
      final radio = await _connect();
      final keys = _connector.contacts.map((c) => c.publicKeyHex).toSet();
      radio
        ..listNoContacts = true
        ..deletedKey = keys.first;
      await _connector.getContacts();
      await _waitFor(() => _connector.contacts.length == keys.length - 1);
      await _waitFor(() => !_connector.knownContactKeys.contains(keys.first));
      expect(
        _connector.contacts.map((c) => c.publicKeyHex).toSet(),
        keys.difference({keys.first}),
      );
    });
  });
}
