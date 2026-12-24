import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../connector/meshcore_connector.dart';
import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/community.dart';
import '../theme/mesh_theme.dart';
import '../utils/channel_qr.dart';
import '../utils/share_origin.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/mesh_nav_tile.dart';
import '../widgets/mesh_ui.dart';
import '../widgets/qr_code_display.dart';

Future<void> pushShareChannelScreen(
  BuildContext context,
  MeshCoreConnector connector,
  Channel channel, {
  Community? community,
}) {
  final name = channel.name.isEmpty
      ? context.l10n.channels_channelIndex(channel.index)
      : channel.name;
  final region = connector.getChannelRegion(channel.index);
  return Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ShareChannelScreen(
        name: name,
        pskHex: channel.pskHex,
        region: region.isEmpty ? null : region,
        communityName: community?.name,
      ),
    ),
  );
}

/// A channel's QR code and link, for adding it on another phone.
class ShareChannelScreen extends StatefulWidget {
  final String name;
  final String pskHex;

  /// The channel's own region, or null when it has none.
  final String? region;

  /// Set for a channel whose key comes from this community's secret.
  final String? communityName;

  const ShareChannelScreen({
    super.key,
    required this.name,
    required this.pskHex,
    this.region,
    this.communityName,
  });

  @override
  State<ShareChannelScreen> createState() => _ShareChannelScreenState();
}

class _ShareChannelScreenState extends State<ShareChannelScreen> {
  bool _includeRegion = true;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final region = widget.region;
    final communityName = widget.communityName;
    final link = buildChannelQrLink(
      name: widget.name,
      pskHex: widget.pskHex,
      region: _includeRegion ? region : null,
    );

    return Scaffold(
      appBar: AppBar(
        title: AdaptiveAppBarTitle(l10n.shareChannel_title),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: MeshSettingsTileTheme(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
            children: [
              MeshInfoCard(l10n.shareChannel_warning),
              MeshCard(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                child: Column(
                  children: [
                    Text(
                      widget.name,
                      textAlign: TextAlign.center,
                      style: MeshTheme.mono(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    LayoutBuilder(
                      builder: (context, constraints) => QrCodeDisplay(
                        data: link,
                        // The code sits in a 16px white frame.
                        size: math.min(220, constraints.maxWidth - 32),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                    Text(
                      l10n.shareChannel_scanHint,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (region != null)
                MeshCard(
                  padding: EdgeInsets.zero,
                  child: SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    secondary: const Icon(Icons.landscape, size: 24),
                    title: Text(l10n.shareChannel_includeRegion),
                    subtitle: Text(l10n.channels_regionSetTo(region)),
                    value: _includeRegion,
                    onChanged: (value) =>
                        setState(() => _includeRegion = value),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _copyLink(link),
                      icon: const Icon(Icons.content_copy, size: 18),
                      label: Text(l10n.shareChannel_copyLink),
                    ),
                    Builder(
                      builder: (buttonContext) => FilledButton.icon(
                        onPressed: () => _share(buttonContext, link),
                        icon: const Icon(Icons.share, size: 18),
                        label: Text(l10n.common_share),
                      ),
                    ),
                  ],
                ),
              ),
              if (communityName != null)
                MeshInfoCard(l10n.shareChannel_communityNote(communityName)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copyLink(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    showDismissibleSnackBar(
      context,
      content: Text(context.l10n.shareChannel_linkCopied),
    );
  }

  Future<void> _share(BuildContext buttonContext, String link) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: link,
          subject: widget.name,
          sharePositionOrigin: shareOriginOf(buttonContext),
        ),
      );
    } catch (_) {
      if (!buttonContext.mounted) return;
      showDismissibleSnackBar(
        buttonContext,
        content: Text(buttonContext.l10n.shareChannel_shareFailed),
      );
    }
  }
}
