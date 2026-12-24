import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../l10n/l10n.dart';
import '../theme/mesh_theme.dart';
import 'mesh_ui.dart';

enum AddConfirmation { add, connect }

/// Asks before something scanned or opened from a link goes on the radio.
/// Resolves to null when the user cancels.
///
/// The sheet follows the connection: without a radio its button is Connect,
/// and it stays disabled until [isReady] says the radio can take the addition.
/// [fromLink] adds a warning about links from outside the app.
Future<AddConfirmation?> showAddConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  required Widget avatar,
  required String name,
  required bool Function(MeshCoreConnector connector) isReady,
  String? type,
  String? keyLabel,
  bool fromLink = false,
}) {
  return showMeshSheet<AddConfirmation>(
    context,
    builder: (sheetContext) {
      final l10n = sheetContext.l10n;
      final scheme = Theme.of(sheetContext).colorScheme;
      final secondary = TextStyle(color: scheme.onSurfaceVariant);
      final connector = sheetContext.watch<MeshCoreConnector>();
      final connecting = connector.state == MeshCoreConnectionState.connecting;
      final waiting =
          connecting || (connector.isConnected && !isReady(connector));
      final offline = !connector.isConnected && !connecting;
      final note = offline
          ? l10n.link_connectToAdd
          : waiting
          ? l10n.link_waitingForRadio
          : null;

      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BottomSheetHeader(title: title),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(message, style: secondary),
            ),
            MeshCard(
              child: Row(
                children: [
                  avatar,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        if (type != null) Text(type, style: secondary),
                        if (keyLabel != null)
                          Text(
                            keyLabel,
                            style: MeshTheme.mono(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (fromLink) MeshInfoCard(l10n.link_trustHint),
            if (note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text(note, style: secondary),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: Text(l10n.common_cancel),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: waiting
                          ? null
                          : () => Navigator.pop(
                              sheetContext,
                              offline
                                  ? AddConfirmation.connect
                                  : AddConfirmation.add,
                            ),
                      child: waiting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              offline ? l10n.common_connect : l10n.common_add,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
