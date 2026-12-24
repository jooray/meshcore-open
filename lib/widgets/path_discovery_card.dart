import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../connector/pending_command_replies.dart';
import '../helpers/path_helper.dart';
import '../l10n/l10n.dart';
import '../models/contact.dart';
import '../utils/radio_guard.dart';
import 'sync_progress_overlay.dart';

/// Asks a contact for the current path in both directions, on tap only, and
/// offers to use the outbound one.
class PathDiscoveryCard extends StatefulWidget {
  final MeshCoreConnector connector;
  final Contact contact;

  /// Sets the discovered path bytes as the contact's path.
  final Future<void> Function(Uint8List pathBytes) onUsePath;

  const PathDiscoveryCard({
    super.key,
    required this.connector,
    required this.contact,
    required this.onUsePath,
  });

  @override
  State<PathDiscoveryCard> createState() => _PathDiscoveryCardState();
}

class _PathDiscoveryCardState extends State<PathDiscoveryCard> {
  bool _running = false;
  bool _usingPath = false;
  PathDiscoveryResponse? _result;
  String? _message;
  Duration? _wait;
  int _elapsedSeconds = 0;
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _discover() async {
    if (_running || !ensureRadioConnected(context)) return;
    final l10n = context.l10n;
    final name = widget.contact.displayName;
    setState(() {
      _running = true;
      _result = null;
      _message = null;
      _wait = null;
      _elapsedSeconds = 0;
    });
    PathDiscoveryResponse? result;
    String? message;
    try {
      result = await widget.connector.discoverContactPath(
        widget.contact,
        onSent: _startTicker,
      );
      if (result == null) message = l10n.pathDiscovery_noAnswer(name);
    } on FirmwareCommandException {
      message = l10n.pathDiscovery_refused;
    } catch (_) {
      message = l10n.pathDiscovery_failed;
    }
    _ticker?.cancel();
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
      _message = message;
    });
  }

  void _startTicker(Duration wait) {
    if (!mounted) return;
    setState(() => _wait = wait);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _elapsedSeconds++);
    });
  }

  Future<void> _usePath(DiscoveredPath path) async {
    setState(() => _usingPath = true);
    try {
      await widget.onUsePath(path.bytes);
    } finally {
      if (mounted) setState(() => _usingPath = false);
    }
  }

  /// Whether every send already goes along [path].
  bool _isInUse(DiscoveredPath path) {
    final contact = widget.contact;
    final override = contact.pathOverride;
    if (override == null || override != path.hopCount) return false;
    return listEquals(contact.pathOverrideBytes ?? const <int>[], path.bytes);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final connector = widget.connector;
    final contact = widget.contact;
    // Servers answer only nodes on their access list, so after a login.
    final needsLogin = contact.type != advTypeChat;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final unsupported =
        connector.isConnected && !connector.supportsPathDiscovery;
    final waitSeconds = _wait?.inSeconds ?? 0;
    final result = _result;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.travel_explore, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    l10n.pathDiscovery_title,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              needsLogin
                  ? l10n.pathDiscovery_hintLogin
                  : l10n.pathDiscovery_hint,
              style: muted,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed:
                  isRadioReadOnly(connector) ||
                      unsupported ||
                      _usingPath ||
                      connector.isDiscoveringPath ||
                      _running
                  ? null
                  : _discover,
              icon: _running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.travel_explore, size: 18),
              label: Text(l10n.pathDiscovery_action),
            ),
            if (unsupported)
              Text(l10n.settings_requiresFirmware('v1.8'), style: muted),
            if (_running && _wait != null) ...[
              const SizedBox(height: 8),
              MeshProgressBar(
                value: (_elapsedSeconds / waitSeconds).clamp(0.0, 1.0),
              ),
              const SizedBox(height: 4),
              Text(l10n.pathDiscovery_waiting(waitSeconds), style: muted),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(_message!, style: theme.textTheme.bodyMedium),
              ),
            ],
            if (result != null) ...[
              const SizedBox(height: 12),
              _direction(
                Icons.arrow_forward,
                l10n.pathDiscovery_outbound(contact.displayName),
                result.outbound,
              ),
              const SizedBox(height: 12),
              _direction(
                Icons.arrow_back,
                l10n.pathDiscovery_inbound(contact.displayName),
                result.inbound,
              ),
              const SizedBox(height: 12),
              if (_isInUse(result.outbound))
                Text(l10n.routing_inUse, style: muted)
              else
                FilledButton.icon(
                  // Overrides are stored without a width, so a path in
                  // another one than the radio's current mode can't be set.
                  onPressed:
                      _usingPath ||
                          (result.outbound.hopCount > 0 &&
                              result.outbound.hashWidth !=
                                  connector.pathHashByteWidth)
                      ? null
                      : () => _usePath(result.outbound),
                  icon: const Icon(Icons.route, size: 18),
                  label: Text(l10n.pathDiscovery_use),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _direction(IconData icon, String label, DiscoveredPath path) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                path.hopCount == 0
                    ? label
                    : '$label • ${l10n.chat_hopsCount(path.hopCount)}',
                style: theme.textTheme.bodyMedium?.copyWith(color: color),
              ),
              Text(
                path.hopCount == 0
                    ? l10n.routing_directNoHops
                    : PathHelper.resolvePathNames(
                        path.bytes,
                        widget.connector.allContacts,
                        path.hashWidth,
                      ),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
