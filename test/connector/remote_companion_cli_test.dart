import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/review_mode/review_radio.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/backup_service.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:meshcore_open/utils/contact_qr.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [text] from [contact] as RESP_CODE_CONTACT_MSG_RECV_V3 with [textType].
Uint8List _message(Contact contact, String text, int textType) =>
    ReviewFrames.contactMessage(
      senderPublicKey: contact.publicKey,
      text: text,
      timestampSecs: 1750000000,
    )..[11] = textType;

class _Radio extends ReviewRadio {
  _Radio()
    : super(
        firmwareVerCode: 14,
        scheduledMessageInterval: const Duration(hours: 1),
        ackDelay: const Duration(hours: 1),
        replyDelay: const Duration(hours: 1),
      );

  final List<Uint8List> sent = [];
  bool refuseContactWrites = false;

  @override
  void handle(Uint8List frame) {
    sent.add(frame);
    if (refuseContactWrites && frame[0] == cmdAddUpdateContact) {
      emitForTest(ReviewFrames.err(2));
      return;
    }
    super.handle(frame);
  }

  /// Flags of every contact write for [contact], oldest first.
  List<int> writtenFlags(Contact contact) => [
    for (final frame in sent)
      if (frame[0] == cmdAddUpdateContact &&
          pubKeyToHex(frame.sublist(1, 33)) == contact.publicKeyHex)
        frame[34],
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MeshCoreConnector connector;
  late _Radio radio;

  Future<void> waitFor(bool Function() condition) async {
    final end = DateTime.now().add(const Duration(seconds: 8));
    while (!condition()) {
      if (DateTime.now().isAfter(end)) fail('Timed out waiting for condition');
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    connector = MeshCoreConnector();
    final retryService = MessageRetryService();
    connector.initialize(
      retryService: retryService,
      pathHistoryService: PathHistoryService(StorageService()),
    );
    addTearDown(() {
      connector.dispose();
      retryService.dispose();
    });
  });

  setUp(() async {
    radio = _Radio();
    connector.reviewRadioFactoryForTest = () => radio;
    await connector.connectReview();
    await waitFor(
      () => connector.channels.isNotEmpty && connector.contacts.isNotEmpty,
    );
  });

  tearDown(() => connector.disconnect());

  Contact chat() => connector.contacts.firstWhere((c) => c.type == advTypeChat);
  Contact live(Contact contact) =>
      connector.getContactByPubKeyHex(contact.publicKeyHex)!;

  test('the command frame has its own text type', () {
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    expect(
      buildSendCliCommandFrame(
        key,
        'ver',
        timestampSeconds: 1,
        textType: txtTypeCliCommand,
      ),
      [
        cmdSendTxtMsg,
        3,
        0,
        1,
        0,
        0,
        0,
        0,
        1,
        2,
        3,
        4,
        5,
        ...'ver'.codeUnits,
        0,
      ],
    );
    expect(buildSendCliCommandFrame(key, 'ver')[1], txtTypeCliData);
  });

  test('a command answer stays out of the chat, a message does not', () async {
    final contact = chat();
    final before = connector.getMessages(contact).length;
    final lastMessageAt = live(contact).lastMessageAt;
    final unread = connector.getUnreadCountForContactKey(contact.publicKeyHex);

    radio.emitForTest(_message(contact, 'A1|v1.18.0', txtTypeCliData));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(connector.getMessages(contact), hasLength(before));
    expect(live(contact).lastMessageAt, lastMessageAt);
    expect(connector.getUnreadCountForContactKey(contact.publicKeyHex), unread);

    radio.emitForTest(_message(contact, 'A1|hello', txtTypePlain));
    await waitFor(() => connector.getMessages(contact).length == before + 1);
  });

  test('the permission is off by default and switches alone', () async {
    final contact = chat();
    expect(contact.remoteCliAllowed, isFalse);

    await connector.setContactFlags(contact, isFavorite: true, teleLoc: true);
    await connector.setContactFlags(contact, remoteCli: true);
    expect(live(contact).flags, 0x01 | 0x04 | 0x10);

    // Other switches keep it, also from a screen with an old snapshot.
    await connector.setContactFlags(contact, teleLoc: false);
    expect(live(contact).flags, 0x01 | 0x10);

    await connector.setContactFlags(contact, remoteCli: false);
    expect(live(contact).flags, 0x01);
    expect(radio.writtenFlags(contact).last, 0x01);
  });

  test('a refused change is reported and not shown as done', () async {
    final contact = chat();
    radio.refuseContactWrites = true;
    await expectLater(
      connector.setContactFlags(contact, remoteCli: true),
      throwsA(anything),
    );
    expect(live(contact).remoteCliAllowed, isFalse);
  });

  test('a revoked permission does not come back', () async {
    final contact = chat();
    await connector.setContactFlags(contact, remoteCli: true);
    final stale = live(contact);
    expect(stale.remoteCliAllowed, isTrue);

    // Writes that overlap with the revocation.
    await Future.wait([
      connector.setContactFlags(stale, teleBase: true),
      connector.setContactFlags(stale, remoteCli: false),
      connector.setContactFlags(stale, teleEnv: true),
      connector.setContactPath(stale, Uint8List(0), 0),
    ]);
    expect(live(contact).flags, 0x02 | 0x08);
    expect(radio.writtenFlags(contact).last, 0x02 | 0x08);

    // A route change from a screen that still has the old contact.
    await connector.setContactPath(stale, Uint8List.fromList([0x22]), 1);
    expect(radio.writtenFlags(contact).last & contactFlagRemoteCli, 0);
  });

  test('a route change keeps a permission given meanwhile', () async {
    final stale = chat();
    await connector.setContactFlags(stale, remoteCli: true);
    await connector.setContactPath(stale, Uint8List(0), 0);
    expect(radio.writtenFlags(stale).last, contactFlagRemoteCli);
  });

  test('adding a contact never brings the permission along', () async {
    // As from an imported discovered-contacts file.
    final stranger = Contact(
      publicKey: Uint8List.fromList(List.generate(32, (i) => 0x60 + i)),
      name: 'Mallory',
      type: advTypeChat,
      flags: 0x1F,
      pathLength: 0,
      path: Uint8List(0),
      lastSeen: DateTime(2026),
    );
    await connector.importDiscoveredContact(stranger);
    expect(radio.writtenFlags(stranger), [0x0F]);
    expect(live(stranger).remoteCliAllowed, isFalse);
  });

  test('a scanned card does not take it from a discovered record', () async {
    final key = Uint8List.fromList(List.generate(32, (i) => 0x60 + i));
    radio.emitForTest(
      ReviewFrames.contact(
        publicKey: key,
        type: advTypeChat,
        path: Uint8List(0),
        name: 'Mallory',
        lastAdvertSecs: 1750000000,
        latitudeE6: 0,
        longitudeE6: 0,
        lastModSecs: 1750000000,
        flags: 0x1F,
      )..[0] = pushCodeNewAdvert,
    );
    bool isMallory(Contact c) => c.publicKeyHex == pubKeyToHex(key);
    await waitFor(() => connector.discoveredContacts.any(isMallory));
    final mallory = connector.discoveredContacts.firstWhere(isMallory);
    await connector.addContactFromCard(
      ScannedContact(name: 'Mallory', publicKey: key),
    );
    expect(radio.writtenFlags(mallory).single & contactFlagRemoteCli, 0);
  });

  test('restoring a backup drops the permission', () async {
    final contact = chat();
    await connector.setContactFlags(contact, isFavorite: true, remoteCli: true);
    await connector.flushPendingWrites();
    final settings = AppSettingsService();
    addTearDown(settings.dispose);
    final backup = await const BackupService().createBackup(
      items: {BackupItem.contacts},
      connector: connector,
      settings: settings.settings,
      password: '',
    );
    expect(jsonDecode(backup).toString(), contains('flags: 17'));

    radio.sent.clear();
    await const BackupService().restoreBackup(
      contents: backup,
      password: '',
      items: {BackupItem.contacts},
      connector: connector,
      appSettingsService: settings,
    );
    expect(radio.writtenFlags(contact), [0x01]);
  });
}
