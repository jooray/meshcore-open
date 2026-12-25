import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import 'companion_setting_tile.dart';
import 'mesh_nav_tile.dart';

/// Switch for the radio's own buzzer. Hidden on radios without one and on
/// firmware older than v1.19, which can't be asked about it.
class BuzzerTile extends StatelessWidget {
  const BuzzerTile({super.key});

  @override
  Widget build(BuildContext context) => CompanionSettingTile(
    name: 'buzzer',
    builder: (_, value, reload) => _BuzzerSwitch(on: _isOn(value), reload),
  );

  /// MeshCore answers `on` or `off`. ZephCore answers a mode, `0 (silent)` to
  /// `3 (sound)`, and takes `on` and `off` for modes 1 and 0.
  static bool _isOn(String value) => value != 'off' && !value.startsWith('0');
}

class _BuzzerSwitch extends StatefulWidget {
  final bool on;
  final Future<void> Function() reload;

  const _BuzzerSwitch(this.reload, {required this.on});

  @override
  State<_BuzzerSwitch> createState() => _BuzzerSwitchState();
}

class _BuzzerSwitchState extends State<_BuzzerSwitch> {
  /// The state being sent to the radio.
  bool? _sending;

  Future<void> _set(bool on) async {
    final l10n = context.l10n;
    final connector = context.read<MeshCoreConnector>();
    setState(() => _sending = on);
    try {
      final reply = await connector.runCompanionCliCommand(
        'set buzzer ${on ? 'on' : 'off'}',
      );
      if (reply.trim() != 'OK') throw FormatException(reply.trim());
    } catch (e) {
      if (mounted) {
        showDismissibleSnackBar(
          context,
          content: Text(
            l10n.settings_error(e is FormatException ? e.message : '$e'),
          ),
        );
      }
    }
    // Also after an error: the radio may have changed it and only its answer
    // was lost.
    await widget.reload();
    if (mounted) setState(() => _sending = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return MeshSettingsTileTheme(
      child: SwitchListTile(
        secondary: const Icon(Icons.volume_up_outlined),
        title: Text(l10n.settings_buzzer),
        subtitle: Text(l10n.settings_buzzerSubtitle),
        value: _sending ?? widget.on,
        onChanged: _sending == null ? _set : null,
      ),
    );
  }
}
