import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import '../utils/radio_guard.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/empty_state.dart';
import '../widgets/mesh_nav_tile.dart';
import '../widgets/mesh_ui.dart';
import '../widgets/radio_disconnected_banner.dart';
import '../widgets/sync_progress_overlay.dart';
import 'backup_create_screen.dart';
import 'connect_screen.dart';

/// Says what a factory reset erases, offers a backup, and resets the radio
/// after the user types a word.
class FactoryResetScreen extends StatefulWidget {
  /// Typed to confirm. The same in every language.
  static const String confirmWord = 'RESET';

  const FactoryResetScreen({super.key});

  @override
  State<FactoryResetScreen> createState() => _FactoryResetScreenState();
}

class _FactoryResetScreenState extends State<FactoryResetScreen> {
  bool _resetting = false;

  /// How the radio was connected when it was reset; null until then.
  MeshCoreTransportType? _resetOver;

  Future<void> _reset() async {
    final l10n = context.l10n;
    final connector = context.read<MeshCoreConnector>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ConfirmDialog(radioName: connector.deviceDisplayName),
    );
    if (confirmed != true || !mounted) return;
    if (!ensureRadioConnected(context)) return;
    final transport = connector.activeTransport;
    setState(() => _resetting = true);
    try {
      await connector.factoryReset();
      if (mounted) setState(() => _resetOver = transport);
    } catch (e) {
      if (!mounted) return;
      showDismissibleSnackBar(
        context,
        content: Text(l10n.settings_error(e.toString())),
      );
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final resetOver = _resetOver;
    return PopScope(
      canPop: !_resetting,
      child: Scaffold(
        appBar: AppBar(
          title: AdaptiveAppBarTitle(l10n.factoryReset_title),
          centerTitle: true,
          bottom: MeshProgressAppBarBottom(active: _resetting),
        ),
        body: SafeArea(
          top: false,
          child: resetOver != null
              ? EmptyState(
                  icon: Icons.restart_alt,
                  title: l10n.factoryReset_doneTitle,
                  subtitle: l10n.factoryReset_doneInfo,
                  action: FilledButton(
                    onPressed: () => Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ConnectScreen(initialTransport: resetOver),
                      ),
                    ),
                    child: Text(l10n.connectSheet_chooseRadio),
                  ),
                )
              : _buildContent(context),
        ),
        // Pinned, as the list is longer than a screen.
        bottomNavigationBar: resetOver != null
            ? null
            : SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: FilledButton.icon(
                  onPressed: _resetting || context.radioReadOnly
                      ? null
                      : _reset,
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  icon: _resetting
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_forever_outlined),
                  label: Text(l10n.factoryReset_title),
                ),
              ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final l10n = context.l10n;
    return MeshSettingsTileTheme(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const RadioDisconnectedBanner(),
          const SizedBox(height: 8),
          MeshInfoCard(l10n.factoryReset_intro),
          SectionHeader(l10n.factoryReset_erased),
          MeshCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.key),
                  title: Text(l10n.factoryReset_identity),
                  subtitle: Text(l10n.factoryReset_identitySubtitle),
                ),
                const Divider(height: 1, indent: 16),
                ListTile(
                  leading: const Icon(Icons.group_outlined),
                  title: Text(l10n.factoryReset_contacts),
                  subtitle: Text(l10n.factoryReset_contactsSubtitle),
                ),
                const Divider(height: 1, indent: 16),
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: Text(l10n.factoryReset_settings),
                  subtitle: Text(l10n.factoryReset_settingsSubtitle),
                ),
              ],
            ),
          ),
          SectionHeader(
            l10n.factoryReset_kept,
            description: l10n.factoryReset_keptInfo,
          ),
          MeshCard(
            padding: EdgeInsets.zero,
            child: MeshNavTile(
              icon: Icons.save_outlined,
              title: l10n.backupRestore_backup,
              subtitle: l10n.factoryReset_backupSubtitle,
              onTap: _resetting
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const BackupCreateScreen(),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Returns true once the word was typed and the button tapped.
class _ConfirmDialog extends StatefulWidget {
  final String radioName;

  const _ConfirmDialog({required this.radioName});

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _confirmed =>
      _controller.text.trim().toUpperCase() == FactoryResetScreen.confirmWord;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.factoryReset_title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.factoryReset_confirmMessage(widget.radioName)),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: l10n.factoryReset_confirmField(
                FactoryResetScreen.confirmWord,
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          child: Text(l10n.factoryReset_title),
        ),
      ],
    );
  }
}
