import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../helpers/scanned_channel_join.dart';
import '../helpers/snack_bar_builder.dart';
import '../helpers/utf8_length_limiter.dart';
import '../l10n/contact_localization.dart';
import '../l10n/l10n.dart';
import '../utils/advert_packet.dart';
import '../utils/app_logger.dart';
import '../utils/channel_qr.dart';
import '../utils/contact_qr.dart';
import '../utils/meshcore_link.dart';
import '../widgets/add_confirm_sheet.dart';
import '../widgets/connect_sheet.dart';
import '../widgets/mesh_ui.dart';

/// Opens `meshcore://` links the system hands to the app: from a browser,
/// another app, or a QR code read by the phone's camera.
///
/// A link only ever opens a confirmation; nothing is added without a tap.
/// Links wait until the first screen is up and no dialog, sheet or menu is
/// open, and only the newest waiting link is kept.
class MeshCoreLinkHandler {
  MeshCoreLinkHandler({
    required this.navigatorKey,
    required this.connector,
    this.links,
  }) {
    routeObserver = _PopupObserver(_scheduleOpen);
  }

  /// Links from the system, starting with the one that launched the app.
  /// Null on platforms where the app does not register the scheme.
  static Stream<String>? platformLinks() {
    if (kIsWeb) return null;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => AppLinks().stringLinkStream,
      _ => null,
    };
  }

  /// How long a link waits for a radio after the user chose Connect.
  static const Duration connectWait = Duration(minutes: 10);

  final GlobalKey<NavigatorState> navigatorKey;
  final MeshCoreConnector connector;
  final Stream<String>? links;

  /// Must be among the app navigator's observers.
  late final NavigatorObserver routeObserver;

  StreamSubscription<String>? _subscription;
  String? _next;
  bool _opening = false;

  /// Link to ask about again once the radio is ready.
  ({String link, DateTime until, bool isChannel})? _afterConnect;

  void attach() {
    _subscription = links?.listen(
      _onLink,
      onError: (Object e) =>
          appLogger.warn('Link stream failed: $e', tag: 'Links'),
    );
    connector.addListener(_onConnectorChanged);
  }

  void dispose() {
    unawaited(_subscription?.cancel());
    connector.removeListener(_onConnectorChanged);
  }

  void _onLink(String link) {
    if (!hasMeshCoreScheme(link)) return;
    _afterConnect = null;
    _next = link;
    _scheduleOpen();
  }

  void _onConnectorChanged() {
    final waiting = _afterConnect;
    if (waiting == null) return;
    final ready = waiting.isChannel
        ? channelsReady(connector)
        : _contactsReady(connector);
    if (!ready) return;
    _afterConnect = null;
    if (DateTime.now().isAfter(waiting.until)) return;
    _next ??= waiting.link;
    _scheduleOpen();
  }

  static bool _contactsReady(MeshCoreConnector connector) =>
      connector.isConnected && !connector.isLoadingContacts;

  /// After the frame: route changes arrive while the navigator is building.
  void _scheduleOpen() {
    if (_next == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => unawaited(_openNext()))
      ..ensureVisualUpdate();
  }

  Future<void> _openNext() async {
    if (_opening || (routeObserver as _PopupObserver).hasPopup) return;
    final context = navigatorKey.currentContext;
    final link = _next;
    if (context == null || link == null) return;
    _next = null;
    _opening = true;
    try {
      await _open(context, link);
    } catch (e) {
      appLogger.warn('Opening a link failed: $e', tag: 'Links');
    } finally {
      _opening = false;
      _scheduleOpen();
    }
  }

  Future<void> _open(BuildContext context, String link) async {
    final parsed = parseMeshCoreLink(link);
    final channel = parsed?.channel;
    if (channel != null) return _openChannel(context, link, channel);

    final contact = parsed?.contact;
    final advert = contact?.advertPacket;
    final identity = advert == null ? null : await readAdvertPacket(advert);
    if (!context.mounted) return;
    if (contact == null || (advert != null && identity == null)) {
      showDismissibleSnackBar(
        context,
        content: Text(context.l10n.link_invalid),
      );
      return;
    }
    await _openContact(
      context,
      link,
      contact,
      publicKey: identity?.publicKey ?? contact.publicKey!,
      name: identity?.name ?? contact.name,
      type: identity?.type ?? contact.type ?? advTypeChat,
    );
  }

  Future<void> _openChannel(
    BuildContext context,
    String link,
    ScannedChannel channel,
  ) async {
    try {
      final result = await joinScannedChannel(
        context,
        connector,
        channel,
        fromLink: true,
      );
      if (result != ChannelJoinResult.connectFirst || !context.mounted) return;
      _connectFor(context, link, isChannel: true);
    } catch (e) {
      appLogger.warn('Adding a channel from a link failed: $e', tag: 'Links');
      if (!context.mounted) return;
      showDismissibleSnackBar(
        context,
        content: Text(context.l10n.channels_qrAddFailed),
      );
    }
  }

  Future<void> _openContact(
    BuildContext context,
    String link,
    ScannedContact contact, {
    required Uint8List publicKey,
    required String name,
    required int type,
  }) async {
    final keyHex = pubKeyToHex(publicKey);
    if (_showKnownContact(context, keyHex)) return;

    final l10n = context.l10n;
    final shortKey = keyHex.substring(0, 12);
    final trimmed = truncateUtf8(name.trim(), maxRadioNameBytes);
    final shownName = trimmed.isEmpty ? shortKey : trimmed;
    final confirmation = await showAddConfirmSheet(
      context,
      title: l10n.contactShare_add,
      message: l10n.link_addContactConfirm,
      avatar: AvatarCircle(name: shownName, size: 44),
      name: shownName,
      type: contactTypeLabel(l10n, type),
      keyLabel: '<$shortKey>',
      isReady: _contactsReady,
      fromLink: true,
    );
    if (confirmation == null || !context.mounted) return;
    if (confirmation == AddConfirmation.connect) {
      _connectFor(context, link, isChannel: false);
      return;
    }

    // The contacts may have finished loading while the sheet was open.
    if (_showKnownContact(context, keyHex)) return;
    var added = true;
    try {
      await connector.addContactFromCard(contact);
    } catch (e) {
      added = false;
      appLogger.warn('Adding a contact from a link failed: $e', tag: 'Links');
    }
    if (!context.mounted) return;
    showDismissibleSnackBar(
      context,
      content: Text(
        added
            ? context.l10n.contacts_contactImported
            : context.l10n.contacts_contactImportFailed,
      ),
    );
  }

  /// A link must not rename or change a contact the user already has.
  bool _showKnownContact(BuildContext context, String keyHex) {
    final l10n = context.l10n;
    final existing = connector.getContactByPubKeyHex(keyHex);
    if (keyHex != connector.selfPublicKeyHex && existing == null) return false;
    showDismissibleSnackBar(
      context,
      content: Text(
        existing == null
            ? l10n.contactShare_isYou
            : l10n.link_contactExists(existing.displayName),
      ),
    );
    return true;
  }

  void _connectFor(
    BuildContext context,
    String link, {
    required bool isChannel,
  }) {
    _afterConnect = (
      link: link,
      until: DateTime.now().add(connectWait),
      isChannel: isChannel,
    );
    // Without a saved radio the Connect screen is already the first screen.
    if (connector.hasRadioData) unawaited(showConnectSheet(context));
  }
}

/// Knows whether a dialog, sheet or menu is open, and reports every change of
/// routes.
class _PopupObserver extends NavigatorObserver {
  _PopupObserver(this._onChanged);

  final VoidCallback _onChanged;
  final Set<Route<dynamic>> _popups = {};

  bool get hasPopup => _popups.isNotEmpty;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _popups.add(route);
    _onChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _removed(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _removed(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PopupRoute) _popups.add(newRoute);
    if (oldRoute != null) _removed(oldRoute);
  }

  void _removed(Route<dynamic> route) {
    _popups.remove(route);
    _onChanged();
  }
}
