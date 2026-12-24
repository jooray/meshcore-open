import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/screens/contacts_screen.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/ui_view_state_service.dart';
import 'package:meshcore_open/storage/contact_discovery_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

class _Connector extends MeshCoreConnector {
  List<Contact> nodes = [];
  bool connected = true;
  String radioKey = 'a0' * 32;
  final List<(String, bool)> removed = [];

  /// Removing this contact fails, as when the radio does not answer.
  String? failOn;
  Completer<void>? gate;

  @override
  bool get isConnected => connected;

  @override
  bool get hasLoadedContacts => true;

  @override
  String get storageKeyHex => radioKey;

  @override
  List<Contact> get contacts => nodes;

  @override
  bool autoAddsContactType(int type) => type == advTypeRepeater;

  @override
  Future<void> removeContact(
    Contact contact, {
    bool keepMessages = false,
  }) async {
    await gate?.future;
    if (contact.name == failOn) throw TimeoutException('no answer');
    removed.add((contact.name, keepMessages));
    nodes = [
      for (final n in nodes)
        if (n.publicKeyHex != contact.publicKeyHex) n,
    ];
  }

  void changed() => notifyListeners();
}

Contact _contact(int id, String name, {int type = advTypeChat, int flags = 0}) {
  return Contact(
    publicKey: Uint8List.fromList(List.filled(32, id)),
    name: name,
    type: type,
    flags: flags,
    pathLength: 0,
    path: Uint8List(0),
    lastSeen: DateTime.fromMillisecondsSinceEpoch(1700000000000),
  );
}

void main() {
  late _Connector connector;
  late UiViewStateService viewState;

  Future<void> pumpScreen(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    connector = _Connector()
      ..nodes = [
        _contact(1, 'Alpha'),
        _contact(2, 'Bravo', flags: contactFlagFavorite),
        _contact(3, 'Hill one', type: advTypeRepeater),
        _contact(4, 'Hill two', type: advTypeRepeater),
      ];
    addTearDown(connector.dispose);
    viewState = UiViewStateService();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
          ChangeNotifierProvider.value(value: AppSettingsService()),
          ChangeNotifierProvider.value(value: viewState),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ContactsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> startSelection(WidgetTester tester, String name) async {
    await tester.longPress(find.textContaining(name));
    await tester.pumpAndSettle();
    final entry = find.text(_l10n.contacts_selectContacts);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }

  testWidgets('taps toggle rows and back clears the selection', (tester) async {
    await pumpScreen(tester);
    await startSelection(tester, 'Hill one');
    expect(find.text(_l10n.chat_selectedCount(1)), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byIcon(Icons.admin_panel_settings_outlined), findsNothing);

    await tester.tap(find.textContaining('Alpha'));
    await tester.longPress(find.textContaining('Bravo'));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.chat_selectedCount(3)), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(3));

    await tester.tap(find.textContaining('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.chat_selectedCount(2)), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_l10n.contacts_title), findsWidgets);
    expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets('select all takes the current search results only', (
    tester,
  ) async {
    await pumpScreen(tester);
    viewState.setContactsSearchText('hill');
    await tester.pumpAndSettle();
    await startSelection(tester, 'Hill one');
    await tester.tap(find.byTooltip(_l10n.chat_selectAll));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.chat_selectedCount(2)), findsOneWidget);
    viewState.setContactsSearchText('');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(2));
  });

  testWidgets('removes the selected contacts after a confirmation', (
    tester,
  ) async {
    await pumpScreen(tester);
    await startSelection(tester, 'Bravo');
    await tester.tap(find.textContaining('Hill one'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(_l10n.contacts_removeFromContacts));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.contacts_removeSelectedConfirm(2)), findsOneWidget);
    expect(
      find.text(_l10n.contacts_removeSelectedFavorites('Bravo')),
      findsOneWidget,
    );
    expect(find.text(_l10n.contacts_removeSelectedAutoAddNote), findsOneWidget);
    await tester.tap(find.text(_l10n.contacts_keepChatHistory));
    connector.gate = Completer<void>();
    await tester.tap(find.text(_l10n.contacts_remove));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text(_l10n.settings_deleteAllContactsProgress(0, 2)),
      findsOneWidget,
    );
    connector.gate!.complete();
    await tester.pumpAndSettle();
    expect(connector.removed, [('Bravo', true), ('Hill one', true)]);
    expect(find.text(_l10n.settings_allContactsDeleted(2)), findsOneWidget);
    expect(find.text(_l10n.contacts_title), findsWidgets);
  });

  testWidgets('stops and says so when the radio does not answer', (
    tester,
  ) async {
    await pumpScreen(tester);
    connector.failOn = 'Bravo';
    await startSelection(tester, 'Alpha');
    await tester.tap(find.byTooltip(_l10n.chat_selectAll));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(_l10n.contacts_removeFromContacts));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_l10n.contacts_remove));
    await tester.pumpAndSettle();
    expect(connector.removed, [('Alpha', false)]);
    expect(
      find.text(_l10n.contacts_removeSelectedIncomplete(1, 4)),
      findsOneWidget,
    );
  });

  testWidgets('offline: export stays available, removing does not', (
    tester,
  ) async {
    await pumpScreen(tester);
    connector.connected = false;
    connector.changed();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await startSelection(tester, 'Alpha');
    IconButton button(String tooltip) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button(_l10n.contacts_removeFromContacts).onPressed, isNull);
    expect(button(_l10n.contacts_exportSelected).onPressed, isNotNull);
  });

  testWidgets('connecting another radio drops the selection', (tester) async {
    await pumpScreen(tester);
    await startSelection(tester, 'Alpha');
    connector.radioKey = 'b0' * 32;
    connector.changed();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.contacts_title), findsWidgets);
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });

  test('export holds only what a node advertises and can be imported', () {
    final connector = MeshCoreConnector();
    addTearDown(connector.dispose);
    final heard = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    final json = connector.exportContactsJson([
      Contact(
        publicKey: Uint8List.fromList(List.filled(32, 1)),
        name: 'Alpha',
        type: advTypeRepeater,
        flags: contactFlagFavorite,
        pathLength: 2,
        path: Uint8List.fromList([0xAB, 0xCD]),
        latitude: 48.1,
        longitude: 17.1,
        lastSeen: heard,
        lastMessageAt: DateTime.fromMillisecondsSinceEpoch(1700009999000),
        rawPacket: Uint8List.fromList([1, 2, 3]),
      ),
      Contact(
        publicKey: Uint8List.fromList(List.filled(32, 2)),
        name: 'Bravo',
        type: advTypeChat,
        pathLength: -1,
        path: Uint8List(0),
        latitude: 48.2,
        longitude: 17.2,
        telemetryFixAt: heard,
        lastSeen: heard,
      ),
    ]);
    final entries = (jsonDecode(json) as List).cast<Map<String, dynamic>>();
    expect(entries.first['flags'], 0);
    expect(entries.first['rawPacket'], isNull);
    expect(entries.first['lastMessageAt'], heard.millisecondsSinceEpoch);
    expect(entries.first.containsKey('path'), isFalse);
    // A telemetry position was given to this user only.
    expect(entries.last['latitude'], isNull);

    final imported = <Contact>[];
    final result = ContactDiscoveryStore().importContactsJson(
      json: json,
      existingContacts: imported,
      knownContactKeys: const {},
    );
    expect(result.imported, 2);
    expect(imported.first.name, 'Alpha');
    expect(imported.first.type, advTypeRepeater);
    expect(imported.first.latitude, 48.1);
    expect(imported.first.isActive, isFalse);
  });
}
