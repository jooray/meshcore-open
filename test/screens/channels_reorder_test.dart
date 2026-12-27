import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/channel.dart';
import 'package:meshcore_open/screens/channels_screen.dart';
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
import 'package:meshcore_open/storage/channel_store.dart';
import 'package:meshcore_open/storage/last_radio_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:meshcore_open/theme/mesh_theme.dart';
import 'package:meshcore_open/widgets/mesh_ui.dart';
import 'package:meshcore_open/widgets/reorder_handle.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
final _radioKey = Uint8List.fromList(List<int>.generate(32, (i) => 0xA0 + i));
final _radioHex = pubKeyToHex(_radioKey);

Uint8List _psk(int seed) =>
    Uint8List.fromList(List<int>.generate(16, (i) => seed + i));

/// Saves an offline radio whose channels have these unread counts.
Future<void> _seed(Map<String, int> unread) async {
  final store = ChannelStore()..setPublicKeyHex = _radioHex;
  final channels = <Channel>[];
  for (final (slot, entry) in unread.entries.indexed) {
    channels.add(
      Channel(
        index: slot,
        name: entry.key,
        psk: _psk(slot * 16),
        unreadCount: entry.value,
      ),
    );
  }
  await store.saveChannels(channels);
  await store.saveSlotChannelIds({
    for (final c in channels) c.index: c.storageId!,
  });
  await LastRadioStore().save(
    LastRadio(
      publicKeyHex: _radioHex,
      name: 'Base',
      transport: LastRadio.transportBle,
      bleRemoteId: 'AA:BB:CC:DD:EE:FF',
      savedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    ),
  );
}

Future<MeshCoreConnector> _pumpChannels(WidgetTester tester) async {
  final connector = MeshCoreConnector();
  addTearDown(connector.dispose);
  await tester.runAsync(connector.restoreLastRadio);
  final storage = StorageService();
  final settings = AppSettingsService();
  await tester.runAsync(() async {
    await settings.loadSettings();
    // Connected tests would otherwise get the network map prompt.
    await settings.setNetworkMapPromptShown(true);
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: connector),
        ChangeNotifierProvider.value(value: MessageRetryService()),
        ChangeNotifierProvider.value(value: PathHistoryService(storage)),
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: BleDebugLogService()),
        ChangeNotifierProvider.value(value: AppDebugLogService()),
        ChangeNotifierProvider.value(value: ChatTextScaleService()),
        ChangeNotifierProvider.value(value: TranslationService(settings)),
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
        home: const ChannelsScreen(),
      ),
    ),
  );
  await _settle(tester);
  return connector;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> _order(MeshCoreConnector connector) => [
  for (final channel in connector.channels) channel.name,
];

Finder _handle(String channel) => find.descendant(
  of: find.ancestor(of: find.text(channel), matching: find.byType(MeshCard)),
  matching: find.byType(ReorderHandle),
);

/// Drags from [start] past the two rows below and lets go.
Future<void> _dragDown(
  WidgetTester tester,
  Offset start, {
  Duration hold = Duration.zero,
}) async {
  final gesture = await tester.startGesture(start);
  await tester.pump(hold);
  expect(find.text(_l10n.channels_dragToReorder), findsNothing);
  for (var i = 0; i < 20; i++) {
    await gesture.moveBy(const Offset(0, 8));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('channels_reorder');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    await _seed({'Alpha': 0, 'Bravo': 0, 'Charlie': 0});
  });

  for (final hold in const [Duration.zero, Duration(seconds: 2)]) {
    testWidgets('A handle held for ${hold.inSeconds} s moves its channel', (
      tester,
    ) async {
      final connector = await _pumpChannels(tester);
      expect(_order(connector), ['Alpha', 'Bravo', 'Charlie']);

      await _dragDown(tester, tester.getCenter(_handle('Alpha')), hold: hold);

      expect(_order(connector), ['Bravo', 'Charlie', 'Alpha']);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('The handle reaches the edges of the card', (tester) async {
    final connector = await _pumpChannels(tester);
    final handle = tester.getRect(_handle('Alpha'));
    expect(handle.width, 56);
    expect(handle.height, greaterThanOrEqualTo(64));

    await _dragDown(tester, handle.bottomRight - const Offset(3, 12));

    expect(_order(connector), ['Bravo', 'Charlie', 'Alpha']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Touching the handle lifts the row before any movement', (
    tester,
  ) async {
    final haptics = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final connector = await _pumpChannels(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(_handle('Alpha')),
    );
    await tester.pump();
    expect(haptics, ['HapticFeedbackType.mediumImpact']);
    await gesture.up();
    await _settle(tester);

    expect(_order(connector), ['Alpha', 'Bravo', 'Charlie']);
    expect(find.byType(ChannelsScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A long press beside the handle still opens the channel menu', (
    tester,
  ) async {
    await _pumpChannels(tester);
    await tester.longPress(find.text('Alpha'));
    await _settle(tester);
    expect(find.text(_l10n.channels_markRead), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A mouse over the handle still shows the tooltip', (
    tester,
  ) async {
    await _pumpChannels(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(_handle('Alpha')));
    addTearDown(mouse.removePointer);
    await _settle(tester);
    expect(find.text(_l10n.channels_dragToReorder), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
