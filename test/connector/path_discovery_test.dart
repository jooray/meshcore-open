import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/connector/pending_command_replies.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/review_mode/review_radio.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _push(List<int> prefix, List<int> paths) =>
    Uint8List.fromList([pushCodePathDiscoveryResponse, 0, ...prefix, ...paths]);

/// Review radio that answers path discovery through [onRequest].
class _DiscoveryRadio extends ReviewRadio {
  _DiscoveryRadio()
    : super(
        scheduledMessageInterval: const Duration(hours: 1),
        ackDelay: const Duration(hours: 1),
        replyDelay: const Duration(hours: 1),
      );

  final List<Uint8List> requests = [];
  void Function(Uint8List frame)? onRequest;

  @override
  void handle(Uint8List frame) {
    if (frame[0] == cmdSendPathDiscoveryReq) {
      requests.add(frame);
      onRequest?.call(frame);
      return;
    }
    super.handle(frame);
  }
}

late MeshCoreConnector _connector;

Future<_DiscoveryRadio> _connect() async {
  final radio = _DiscoveryRadio();
  _connector.reviewRadioFactoryForTest = () => radio;
  await _connector.connectReview();
  addTearDown(_connector.disconnect);
  final end = DateTime.now().add(const Duration(seconds: 8));
  while (_connector.channels.isEmpty || _connector.contacts.isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out connecting');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return radio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final prefix = [1, 2, 3, 4, 5, 6];

  group('frames', () {
    test('request carries the reserved byte and the full key', () {
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      expect(buildPathDiscoveryRequestFrame(key), [52, 0, ...key]);
      expect(
        replyCodeForCommand(buildPathDiscoveryRequestFrame(key)),
        respCodeSent,
      );
    });

    test('parses both directions with their own hash widths', () {
      final response = parsePathDiscoveryResponse(
        _push(prefix, [0x42, 0xA1, 0xA2, 0xB1, 0xB2, 0x03, 9, 8, 7]),
      )!;
      expect(response.publicKeyPrefix, prefix);
      expect(response.outbound.hopCount, 2);
      expect(response.outbound.hashWidth, 2);
      expect(response.outbound.bytes, [0xA1, 0xA2, 0xB1, 0xB2]);
      expect(response.inbound.hopCount, 3);
      expect(response.inbound.hashWidth, 1);
      expect(response.inbound.bytes, [9, 8, 7]);
    });

    test('parses a contact in direct range', () {
      final response = parsePathDiscoveryResponse(_push(prefix, [0x40, 0]))!;
      expect(response.outbound.hopCount, 0);
      expect(response.outbound.bytes, isEmpty);
      expect(response.inbound.hopCount, 0);
    });

    test('rejects truncated paths, reserved widths and other frames', () {
      for (final paths in <List<int>>[
        [], // no lengths
        [0x02, 1], // outbound cut short
        [0x01, 1], // no inbound length
        [0x00, 0x42, 1, 2, 3], // inbound cut short
        [0xC1, 1, 2, 3, 4, 0], // four-byte hashes are reserved
        [0x61, ...List.filled(66, 1), 0], // longer than 64 bytes
      ]) {
        expect(parsePathDiscoveryResponse(_push(prefix, paths)), isNull);
      }
      expect(parsePathDiscoveryResponse(Uint8List(0)), isNull);
      expect(
        parsePathDiscoveryResponse(_push(prefix, [0, 0])..[0] = 0x8C),
        isNull,
      );
    });

    test('SENT keeps the tag unsigned and needs all fields', () {
      final frame = Uint8List.fromList([6, 1, 0xFF, 0xFF, 0xFF, 0xFF, 1, 1]);
      expect(parseSentFrame(frame), isNull);
      expect(parseSentFrame(Uint8List.fromList([...frame, 0, 0])), (
        isFlood: true,
        tag: 0xFFFFFFFF,
        timeoutMs: 0x101,
      ));
    });
  });

  group('connector', () {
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

    Contact chat() =>
        _connector.contacts.firstWhere((c) => c.type == advTypeChat);

    test('returns the answer of this contact only, one at a time', () async {
      final radio = await _connect();
      final contact = chat();
      radio.onRequest = (_) {
        radio.emitForTest(
          ReviewFrames.sent(flood: true, ackHash: 7, timeoutMs: 3000),
        );
        radio.emitForTest(_push([9, 9, 9, 9, 9, 9], [0x01, 0x55, 0]));
        radio.emitForTest(
          _push(contact.publicKey.sublist(0, 6), [0x01, 0xAB, 0x01, 0xCD]),
        );
      };

      Duration? wait;
      final pending = _connector.discoverContactPath(
        contact,
        onSent: (timeout) => wait = timeout,
      );
      expect(_connector.isDiscoveringPath, isTrue);
      await expectLater(
        _connector.discoverContactPath(contact),
        throwsStateError,
      );

      final response = await pending;
      expect(response!.outbound.bytes, [0xAB]);
      expect(response.inbound.bytes, [0xCD]);
      expect(wait, greaterThan(const Duration(seconds: 3)));
      expect(_connector.isDiscoveringPath, isFalse);
      expect(radio.requests, hasLength(1));
    });

    test('takes its own SENT, not the one of an earlier message', () async {
      final radio = await _connect();
      final contact = chat();
      radio.onRequest = (_) {
        radio.emitForTest(
          ReviewFrames.sent(flood: true, ackHash: 0xBEEF, timeoutMs: 4000),
        );
      };
      final message = _connector.sendMeshRequest(
        buildSendTextMsgFrame(contact.publicKey, 'hello'),
      );
      final request = _connector.sendMeshRequest(
        buildPathDiscoveryRequestFrame(contact.publicKey),
      );
      expect((await message).tag, isNot(0xBEEF));
      expect((await request).tag, 0xBEEF);
      expect((await request).timeoutMs, 4000);
    });

    test('a refusal is reported and releases the lock', () async {
      final radio = await _connect();
      radio.onRequest = (_) => radio.emitForTest(ReviewFrames.err(2));
      await expectLater(
        _connector.discoverContactPath(chat()),
        throwsA(isA<FirmwareCommandException>()),
      );
      expect(_connector.isDiscoveringPath, isFalse);
    });
  });
}
