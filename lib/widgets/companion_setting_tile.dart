import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import 'settings_reveal.dart';

/// Reads a setting of the connected radio with its command line, `get name`.
/// Null when the firmware doesn't have it.
Future<String?> readCompanionSetting(
  MeshCoreConnector connector,
  String name,
) async =>
    companionSettingValue(await connector.runCompanionCliCommand('get $name'));

/// The value in a `get` reply, which the firmware writes as `> value`.
/// Anything else is an error, such as `Unknown command`.
String? companionSettingValue(String reply) =>
    reply.startsWith('> ') ? reply.substring(2).trimRight() : null;

/// A settings row for something only some boards or firmware versions have.
/// Hidden until the radio has answered `get [name]` with a value. Starts with
/// a divider, so it goes under another row of a card.
class CompanionSettingTile extends StatelessWidget {
  final String name;

  /// Builds the row. `reload` reads the value from the radio again.
  final Widget Function(
    BuildContext context,
    String value,
    Future<void> Function() reload,
  )
  builder;

  const CompanionSettingTile({
    super.key,
    required this.name,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final radio = context.select<MeshCoreConnector, String?>(
      (c) =>
          c.isConnected && c.supportsCompanionCli ? c.selfPublicKeyHex : null,
    );
    if (radio == null) return const SizedBox.shrink();
    // Another radio, or the same one after a reconnect, is asked again.
    return _LoadedTile(key: ValueKey(radio), name: name, builder: builder);
  }
}

class _LoadedTile extends StatefulWidget {
  final String name;
  final Widget Function(BuildContext, String, Future<void> Function()) builder;

  const _LoadedTile({super.key, required this.name, required this.builder});

  @override
  State<_LoadedTile> createState() => _LoadedTileState();
}

class _LoadedTileState extends State<_LoadedTile> {
  String? _value;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await readCompanionSetting(
        context.read<MeshCoreConnector>(),
        widget.name,
      );
      if (mounted) setState(() => _value = value);
    } catch (_) {
      // No answer or the link dropped: keep what is known.
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    return RevealOnEnable(
      visible: value != null,
      child: value == null
          ? const SizedBox.shrink()
          : Column(
              children: [
                const Divider(height: 1, indent: 16),
                widget.builder(context, value, _load),
              ],
            ),
    );
  }
}
