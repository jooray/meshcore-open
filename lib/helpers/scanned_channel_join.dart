import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../connector/meshcore_connector.dart';
import '../l10n/l10n.dart';
import '../storage/region_store.dart';
import '../theme/mesh_theme.dart';
import '../utils/channel_qr.dart';
import '../widgets/add_confirm_sheet.dart';
import '../widgets/mesh_ui.dart';
import 'channel_slots.dart';
import 'snack_bar_builder.dart';
import 'utf8_length_limiter.dart';

enum ChannelJoinResult { added, notAdded, connectFirst }

/// Whether the radio's channel list is complete, so free slots are known.
bool channelsReady(MeshCoreConnector connector) =>
    connector.isConnected &&
    connector.hasLoadedChannels &&
    !connector.isSyncingChannels;

/// Asks to add a channel from an official channel QR code or link, then adds
/// it to a free slot. Throws when the radio does not take it.
/// [ChannelJoinResult.connectFirst] means the user chose Connect instead.
Future<ChannelJoinResult> joinScannedChannel(
  BuildContext context,
  MeshCoreConnector connector,
  ScannedChannel channel, {
  bool fromLink = false,
}) async {
  final name = truncateUtf8(channel.name, maxRadioNameBytes);
  final region = channel.region;
  if (_showAlreadyOnRadio(context, connector, channel, name)) {
    return ChannelJoinResult.notAdded;
  }

  final confirmation = await showAddConfirmSheet(
    context,
    title: context.l10n.channels_joinChannelTitle,
    message: context.l10n.channels_joinChannelConfirm(name),
    avatar: AvatarCircle(
      name: name,
      icon: Icons.lock,
      color: MeshPalette.blue,
      size: 44,
    ),
    name: name,
    type: region == null ? null : context.l10n.channels_regionSetTo(region),
    isReady: channelsReady,
    fromLink: fromLink,
  );
  if (confirmation == null || !context.mounted) {
    return ChannelJoinResult.notAdded;
  }
  if (confirmation == AddConfirmation.connect) {
    return ChannelJoinResult.connectFirst;
  }

  // The list may have finished loading while the sheet was open.
  if (_showAlreadyOnRadio(context, connector, channel, name)) {
    return ChannelJoinResult.notAdded;
  }
  final index = resolveFreeChannelSlot(context, connector);
  if (index == null) return ChannelJoinResult.notAdded;

  await connector.setChannel(index, name, channel.psk);
  if (region != null) await _applyRegion(connector, channel.psk, region);
  if (!context.mounted) return ChannelJoinResult.notAdded;
  showDismissibleSnackBar(
    context,
    content: Text(context.l10n.channels_channelAdded(name)),
    backgroundColor: MeshPalette.signal,
  );
  return ChannelJoinResult.added;
}

bool _showAlreadyOnRadio(
  BuildContext context,
  MeshCoreConnector connector,
  ScannedChannel channel,
  String name,
) {
  if (!connector.channels.any((c) => listEquals(c.psk, channel.psk))) {
    return false;
  }
  showDismissibleSnackBar(
    context,
    content: Text(context.l10n.channels_alreadyOnRadio(name)),
  );
  return true;
}

/// Assigns the scanned region to the channel just added. The refresh after
/// the write tells which slot really holds the key.
Future<void> _applyRegion(
  MeshCoreConnector connector,
  Uint8List psk,
  Region region,
) async {
  final added = connector.channels
      .where((c) => listEquals(c.psk, psk))
      .firstOrNull;
  if (added == null) return;
  // The region picker only offers names from this list.
  RegionStore().addRegion(region);
  await connector.setChannelRegion(added.index, region);
}
