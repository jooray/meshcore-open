import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../l10n/l10n.dart';
import '../models/channel_message.dart';
import '../models/contact.dart';
import '../utils/app_logger.dart';
import '../utils/radio_guard.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/empty_state.dart';
import '../widgets/mesh_ui.dart';
import '../widgets/sync_progress_overlay.dart';
import 'channel_message_path_screen.dart';

/// Asks the radio which repeaters [contact]'s last advert came through, then
/// shows them on the packet path page.
class AdvertPathScreen extends StatefulWidget {
  final Contact contact;

  const AdvertPathScreen({super.key, required this.contact});

  static void open(BuildContext context, Contact contact) {
    if (!ensureRadioConnected(context)) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AdvertPathScreen(contact: contact)),
    );
  }

  @override
  State<AdvertPathScreen> createState() => _AdvertPathScreenState();
}

class _AdvertPathScreenState extends State<AdvertPathScreen> {
  late final bool _supported;
  bool _loading = false;
  bool _failed = false;
  AdvertPath? _path;

  @override
  void initState() {
    super.initState();
    _supported = context.read<MeshCoreConnector>().supportsAdvertPath;
    if (_supported) _load();
  }

  Future<void> _load() async {
    final connector = context.read<MeshCoreConnector>();
    _loading = true;
    _failed = false;
    try {
      _path = await connector.getAdvertPath(widget.contact.publicKey);
    } catch (e) {
      appLogger.warn('Advert path request failed: $e', tag: 'AdvertPath');
      _failed = true;
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  void _retry() {
    _load();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final contact = widget.contact;
    final path = _path;
    if (path != null) {
      return ChannelMessagePathScreen(
        advert: true,
        // Hops are listed from the sender, as in a channel message.
        channelMessage: true,
        message: ChannelMessage(
          senderKey: contact.publicKey,
          // Nodes can advertise without a name.
          senderName: contact.displayName.isNotEmpty
              ? contact.displayName
              : contact.publicKeyHex.substring(0, 8),
          text: '',
          timestamp: path.receivedAt,
          isOutgoing: false,
          pathLength: path.hopCount,
          pathBytes: path.path,
          pathHashWidth: path.hashWidth,
        ),
      );
    }
    final readOnly = context.radioReadOnly;
    return Scaffold(
      appBar: AppBar(
        title: AdaptiveAppBarTitle(l10n.advertPath_title),
        bottom: MeshProgressAppBarBottom(active: _loading),
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const SizedBox.shrink()
            : _failed
            ? ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  ErrorRetryCard(
                    message: l10n.advertPath_failed,
                    retryLabel: l10n.common_retry,
                    onRetry: readOnly ? null : _retry,
                  ),
                ],
              )
            : EmptyState(
                icon: Icons.route_outlined,
                title: _supported
                    ? l10n.advertPath_notFound
                    : l10n.settings_requiresFirmware('v1.7.1'),
                subtitle: _supported ? l10n.advertPath_notFoundHint : null,
              ),
      ),
    );
  }
}
