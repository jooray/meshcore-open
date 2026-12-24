import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/screens/chat_screen.dart';
import 'package:meshcore_open/services/app_debug_log_service.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/ble_debug_log_service.dart';
import 'package:meshcore_open/services/chat_text_scale_service.dart';
import 'package:meshcore_open/services/image_codec_service.dart';
import 'package:meshcore_open/services/map_tile_cache_service.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/network_map/network_map_upload_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/received_image_store.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/services/timeout_prediction_service.dart';
import 'package:meshcore_open/services/translation_service.dart';
import 'package:meshcore_open/services/ui_view_state_service.dart';
import 'package:meshcore_open/theme/mesh_theme.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

class _FakeConnector extends MeshCoreConnector {
  _FakeConnector({required this.supported});

  final bool supported;
  bool refuse = false;
  Contact alice = Contact(
    publicKey: Uint8List.fromList(List.generate(32, (i) => i + 1)),
    name: 'Alice',
    type: advTypeChat,
    pathLength: 0,
    path: Uint8List(0),
    lastSeen: DateTime(2026),
  );

  @override
  bool get isConnected => true;

  @override
  bool get supportsRemoteCompanionCli => supported;

  @override
  List<Contact> get contacts => [alice];

  @override
  Future<void> setContactFlags(
    Contact contact, {
    bool? isFavorite,
    bool? teleBase,
    bool? teleLoc,
    bool? teleEnv,
    bool? remoteCli,
  }) async {
    if (refuse) throw StateError('refused');
    alice = alice.copyWith(flags: remoteCli! ? contactFlagRemoteCli : 0);
  }
}

Future<Widget> _app(
  WidgetTester tester,
  MeshCoreConnector connector,
  Widget home,
) async {
  final storage = StorageService();
  final settings = AppSettingsService();
  await tester.runAsync(settings.loadSettings);
  final translation = TranslationService(settings);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: connector),
      ChangeNotifierProvider.value(value: MessageRetryService()),
      ChangeNotifierProvider.value(value: PathHistoryService(storage)),
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: BleDebugLogService()),
      ChangeNotifierProvider.value(value: AppDebugLogService()),
      ChangeNotifierProvider.value(value: ChatTextScaleService()),
      ChangeNotifierProvider.value(value: translation),
      ChangeNotifierProvider.value(value: UiViewStateService()),
      Provider.value(value: storage),
      ChangeNotifierProvider.value(
        value: MapTileCacheService(appSettingsService: settings),
      ),
      ChangeNotifierProvider.value(value: TimeoutPredictionService(storage)),
      ChangeNotifierProvider.value(value: ImageCodecService(settings)),
      ChangeNotifierProvider.value(value: ReceivedImageStore()),
      ChangeNotifierProvider.value(
        value: NetworkMapUploadService(
          connector: connector,
          settings: settings,
        ),
      ),
    ],
    child: MaterialApp(
      theme: MeshTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('remote_cli_test');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );

  Future<_FakeConnector> openContactSettings(
    WidgetTester tester, {
    bool supported = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await tester.runAsync(PrefsManager.initialize);
    final connector = _FakeConnector(supported: supported);
    addTearDown(connector.dispose);
    await tester.pumpWidget(
      await _app(tester, connector, ChatScreen(contact: connector.alice)),
    );
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await _settle(tester);
    expect(find.text(_l10n.remoteCli_title), findsOneWidget);
    await tester.tap(find.text(_l10n.contact_settings).last);
    await _settle(tester);
    await tester.ensureVisible(find.text(_l10n.contact_remoteCli));
    await _settle(tester);
    return connector;
  }

  SwitchListTile permission(WidgetTester tester) =>
      tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, _l10n.contact_remoteCli),
      );

  testWidgets('allowing remote commands needs a confirmation', (tester) async {
    final connector = await openContactSettings(tester);
    expect(permission(tester).value, isFalse);

    await tester.tap(find.text(_l10n.contact_remoteCli));
    await _settle(tester);
    expect(find.textContaining('without asking you'), findsOneWidget);
    await tester.tap(find.text(_l10n.common_cancel));
    await _settle(tester);
    expect(permission(tester).value, isFalse);
    expect(connector.alice.remoteCliAllowed, isFalse);

    await tester.tap(find.text(_l10n.contact_remoteCli));
    await _settle(tester);
    await tester.tap(find.text(_l10n.contact_remoteCliConfirmAllow));
    await _settle(tester);
    expect(permission(tester).value, isTrue);

    // A refused change is said, and the switch stays.
    connector.refuse = true;
    await tester.tap(find.text(_l10n.contact_remoteCli));
    await _settle(tester);
    expect(permission(tester).value, isTrue);
    expect(find.text(_l10n.contact_remoteCliNotSaved), findsOneWidget);

    // Taking it back asks nothing.
    connector.refuse = false;
    await tester.tap(find.text(_l10n.contact_remoteCli));
    await _settle(tester);
    expect(permission(tester).value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the switch is off on firmware without the permission', (
    tester,
  ) async {
    await openContactSettings(tester, supported: false);
    expect(permission(tester).onChanged, isNull);
    expect(find.text(_l10n.settings_requiresFirmware('v1.18')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
