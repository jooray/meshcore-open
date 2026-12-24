import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../helpers/repeater_anon_request.dart';
import '../helpers/snack_bar_builder.dart';
import '../l10n/contact_localization.dart';
import '../l10n/l10n.dart';
import '../models/contact.dart';
import '../theme/mesh_theme.dart';
import '../utils/radio_guard.dart';
import 'contact_visuals.dart';
import 'mesh_ui.dart';

/// Answers of one repeater; [regions] is null when only that one is missing.
typedef _RepeaterInfo = ({RepeaterOwner owner, Set<String>? regions});

/// Opens the nearby-node scan (#570): a zero-hop DISCOVER_REQ whose answers
/// are listed live and can be added as contacts.
Future<void> showNodeScanSheet(
  BuildContext context,
  MeshCoreConnector connector,
) {
  return showMeshSheet<void>(
    context,
    builder: (_) => NodeScanSheet(connector: connector),
  );
}

class NodeScanSheet extends StatefulWidget {
  const NodeScanSheet({super.key, required this.connector});

  final MeshCoreConnector connector;

  @override
  State<NodeScanSheet> createState() => _NodeScanSheetState();
}

class _NodeScanSheetState extends State<NodeScanSheet> {
  final List<NodeDiscoverResponse> _results = [];
  final Set<String> _adding = {};

  /// By response key; null means the repeater did not answer.
  final Map<String, _RepeaterInfo?> _info = {};
  final Completer<void> _closed = Completer<void>();

  /// The repeater being asked. The radio tracks one request at a time.
  String? _asking;
  StreamSubscription<NodeDiscoverResponse>? _subscription;
  bool _scanning = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  @override
  void dispose() {
    _closed.complete();
    _subscription?.cancel();
    super.dispose();
  }

  void _startScan() {
    _subscription?.cancel();
    setState(() {
      _results.clear();
      _scanning = true;
      _failed = false;
    });
    _subscription = widget.connector.discoverNearbyNodes().listen(
      (response) {
        if (!mounted) return;
        setState(() {
          _results
            ..add(response)
            ..sort((a, b) => b.snr.compareTo(a.snr));
        });
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() => _failed = true);
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _scanning = false);
      },
    );
  }

  bool _isContact(NodeDiscoverResponse response) {
    final keyHex = response.publicKeyHex;
    return widget.connector.contacts.any(
      (contact) => contact.publicKeyHex.startsWith(keyHex),
    );
  }

  bool _canAsk(NodeDiscoverResponse response, Contact contact) =>
      response.nodeType == advTypeRepeater &&
      contact.publicKey.length == pubKeySize &&
      (_isContact(response) || widget.connector.supportsAnonRequestToUnsaved);

  Future<void> _askForInfo(NodeDiscoverResponse response) async {
    if (_asking != null || !ensureRadioConnected(context)) return;
    final keyHex = response.publicKeyHex;
    setState(() {
      _asking = keyHex;
      _info.remove(keyHex);
    });
    Future<Uint8List?> ask(int requestType) => requestFromRepeaterWithoutLogin(
      widget.connector,
      // Read again for each request: the first one may have changed its path.
      widget.connector.contactForDiscoverResponse(response),
      requestType: requestType,
      cancel: _closed.future,
    );

    final ownerReply = await ask(anonReqTypeOwner);
    final owner = ownerReply == null ? null : parseRepeaterOwner(ownerReply);
    _RepeaterInfo? info;
    if (owner != null && mounted) {
      final regions = await ask(anonReqTypeRegions);
      info = (
        owner: owner,
        regions: regions == null ? null : parseRepeaterRegions(regions),
      );
    }
    if (!mounted) return;
    setState(() {
      _asking = null;
      _info[keyHex] = info;
    });
  }

  Future<void> _add(NodeDiscoverResponse response) async {
    final keyHex = response.publicKeyHex;
    setState(() => _adding.add(keyHex));
    var contact = widget.connector.contactForDiscoverResponse(response);
    final fetchedName = _info[keyHex]?.owner.name;
    if (fetchedName != null && !_isKnownNode(contact)) {
      contact = contact.copyWith(name: fetchedName);
    }
    var imported = false;
    try {
      imported = await widget.connector.importDiscoveredContact(contact);
    } catch (_) {
      imported = false;
    }
    if (!mounted) return;
    setState(() => _adding.remove(keyHex));
    showDismissibleSnackBar(
      context,
      content: Text(
        imported
            ? context.l10n.discoveredContacts_contactAdded
            : context.l10n.contacts_contactImportFailed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = _failed
        ? l10n.discoveredContacts_scanFailed
        : _scanning
        ? l10n.discoveredContacts_scanning
        : l10n.discoveredContacts_scanFound(_results.length);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BottomSheetHeader(
            title: l10n.discoveredContacts_scanTitle,
            subtitle: status,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              l10n.discoveredContacts_scanExplanation,
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          ),
          if (_scanning) const LinearProgressIndicator(minHeight: 3),
          Flexible(
            child: _results.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: _scanning
                        ? const SizedBox.shrink()
                        : Text(
                            l10n.discoveredContacts_scanNoResults,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 15),
                          ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    itemCount: _results.length,
                    itemBuilder: (context, index) =>
                        _buildResult(context, _results[index]),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: FilledButton.icon(
              onPressed: _scanning ? null : _startScan,
              icon: const Icon(Icons.radar, size: 20),
              label: Text(l10n.discoveredContacts_scanAgain),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResult(BuildContext context, NodeDiscoverResponse response) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final contact = widget.connector.contactForDiscoverResponse(response);
    final known = _isKnownNode(contact);
    final inContacts = _isContact(response);
    final adding = _adding.contains(response.publicKeyHex);
    final info = _info[response.publicKeyHex];
    final name = known || contact.customName != null
        ? contact.displayName
        : info?.owner.name ?? contact.displayName;
    final color = contactTypeColor(response.nodeType);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MeshCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AvatarCircle(
                  name: name,
                  size: 42,
                  color: color,
                  iconSlot: contactTypeIconSlot(response.nodeType),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Let the chip shrink too, so it can't squeeze the
                          // name to nothing on narrow screens or large text.
                          Flexible(
                            child: StatusChip(
                              label: contact.typeLabel(l10n).toUpperCase(),
                              color: color,
                              icon: contactTypeIconSlot(
                                response.nodeType,
                              )?.icon,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          SignalBars(snr: response.snr, height: 16),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              l10n.discoveredContacts_scanSignal(
                                response.snr.toStringAsFixed(1),
                                response.remoteSnr.toStringAsFixed(1),
                              ),
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        inContacts
                            ? l10n.discoveredContacts_scanInContacts
                            : known || info != null
                            ? contact.shortPubKeyHex
                            : l10n.discoveredContacts_scanNameLater,
                        style: MeshTheme.mono(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (inContacts)
                  Icon(Icons.check_circle, size: 24, color: MeshPalette.signal)
                else if (adding)
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    tooltip: l10n.discoveredContacts_addContact,
                    icon: const Icon(Icons.person_add_alt_1),
                    // Not while this repeater is being asked: its name is about
                    // to replace the placeholder one.
                    onPressed:
                        response.hasFullKey && _asking != response.publicKeyHex
                        ? () => _add(response)
                        : null,
                  ),
              ],
            ),
            if (_canAsk(response, contact)) _buildInfo(context, response),
          ],
        ),
      ),
    );
  }

  Widget _buildInfo(BuildContext context, NodeDiscoverResponse response) {
    final l10n = context.l10n;
    final keyHex = response.publicKeyHex;
    final asking = _asking == keyHex;
    final asked = _info.containsKey(keyHex);
    final info = _info[keyHex];
    final regions = info?.regions;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (asked) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              info == null
                  ? l10n.discoveredContacts_infoNoAnswer
                  : [
                      l10n.discoveredContacts_infoName(info.owner.name),
                      info.owner.ownerInfo.isEmpty
                          ? l10n.discoveredContacts_infoOwnerNotSet
                          : l10n.discoveredContacts_infoOwner(
                              info.owner.ownerInfo,
                            ),
                      regions == null
                          ? l10n.discoveredContacts_infoRegionsNoAnswer
                          : regions.isEmpty
                          ? l10n.discoveredContacts_infoRegionsNone
                          : l10n.discoveredContacts_infoRegions(
                              regions.join(', '),
                            ),
                    ].join('\n'),
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ],
        if (info == null || regions == null)
          TextButton.icon(
            onPressed: _asking != null || !widget.connector.isConnected
                ? null
                : () => _askForInfo(response),
            icon: asking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.info_outline, size: 18),
            label: Text(
              asking
                  ? l10n.discoveredContacts_infoWaiting
                  : asked
                  ? l10n.common_retry
                  : l10n.discoveredContacts_infoGet,
            ),
          ),
      ],
    );
  }

  bool _isKnownNode(Contact contact) =>
      contact.isActive ||
      widget.connector.discoveredContacts.any(
        (c) => c.publicKeyHex == contact.publicKeyHex,
      );
}
