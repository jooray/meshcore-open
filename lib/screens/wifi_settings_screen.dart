import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../helpers/snack_bar_builder.dart';
import '../helpers/utf8_length_limiter.dart';
import '../l10n/l10n.dart';
import '../utils/radio_guard.dart';
import '../widgets/backup_item_list.dart';
import '../widgets/companion_setting_tile.dart';
import '../widgets/confirm_clear_dialog.dart';
import '../widgets/mesh_ui.dart';
import '../widgets/reboot_to_apply_card.dart';
import '../widgets/unsaved_changes_guard.dart';

/// The Wi-Fi network the radio joins, so the app can reach it over TCP.
/// Everything goes through the radio's command line and is used after a
/// reboot.
class WifiSettingsScreen extends StatefulWidget {
  /// Port the firmware listens on (TCP_PORT in the companion firmware).
  static const int tcpPort = 5000;

  /// The radio cuts longer values off without an error.
  static const int maxSsidBytes = 32;
  static const int maxPasswordBytes = 63;

  const WifiSettingsScreen({super.key});

  @override
  State<WifiSettingsScreen> createState() => _WifiSettingsScreenState();
}

class _WifiSettingsScreenState extends State<WifiSettingsScreen> {
  final _page = GlobalKey<SaveToRadioPageState>();
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  late final MeshCoreConnector _connector;
  late bool _wasConnected;

  bool _loaded = false;
  bool _loadFailed = false;
  bool _savedEnabled = false;
  String _savedSsid = '';
  bool _enabled = false;

  /// The radio's address in its network, null while it isn't in one.
  String? _address;
  bool _rebootNeeded = false;

  @override
  void initState() {
    super.initState();
    _connector = context.read<MeshCoreConnector>();
    _wasConnected = _ready;
    _connector.addListener(_onConnector);
    _ssid.addListener(_onEdit);
    _password.addListener(_onEdit);
    if (_wasConnected) _load();
  }

  @override
  void dispose() {
    _connector.removeListener(_onConnector);
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  void _onEdit() => setState(() {});

  bool get _ready => _connector.isConnected && _connector.supportsCompanionCli;

  /// Reads again after a reconnect: the reboot may have changed the status.
  void _onConnector() {
    if (_ready == _wasConnected) return;
    _wasConnected = _ready;
    if (_ready) _load();
  }

  Future<String> _read(String name) async {
    final value = await readCompanionSetting(_connector, name);
    if (value == null) throw FormatException(name);
    return value;
  }

  Future<void> _load() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      final enabled = await _read('wifi.enabled') != '0';
      final ssid = await _read('wifi.ssid');
      final up = await _read('wifi.status') == 'connected';
      final ip = up ? await _read('wifi.ip') : null;
      if (!mounted) return;
      setState(() {
        // Edits stay; only the saved values and the status are new.
        final edited = _loaded && _hasChanges;
        _savedEnabled = enabled;
        _savedSsid = ssid == '(not set)' ? '' : ssid;
        _address = ip;
        _loaded = true;
        if (!edited) {
          _enabled = _savedEnabled;
          _ssid.text = _savedSsid;
        }
      });
    } catch (_) {
      // Offline, the banner says enough and a reconnect reads again.
      if (mounted && !_loaded && _ready) setState(() => _loadFailed = true);
    }
  }

  bool get _ssidChanged => _ssid.text != _savedSsid;

  bool get _hasChanges =>
      _loaded &&
      (_enabled != _savedEnabled ||
          _ssidChanged ||
          (_password.text.isNotEmpty && _ssid.text.isNotEmpty));

  int get _ssidOver =>
      utf8ByteLength(_ssid.text) - WifiSettingsScreen.maxSsidBytes;
  int get _passwordOver =>
      utf8ByteLength(_password.text) - WifiSettingsScreen.maxPasswordBytes;

  /// Sends a `set` command. The reply isn't shown or logged, as an error in
  /// it could repeat the password.
  Future<void> _set(String setting) async {
    final reply = await _connector.runCompanionCliCommand('set $setting');
    if (companionSettingValue(reply) == null) {
      throw FormatException(setting.split(' ').first);
    }
  }

  Future<bool> _save() async {
    final l10n = context.l10n;
    final ssid = _ssid.text;
    final password = _password.text;
    final enabled = _enabled;
    final overWifi =
        _connector.activeTransport == MeshCoreTransportType.tcp &&
        _address != null;
    if (overWifi && (!enabled || ssid.isEmpty)) {
      final confirmed = await showConfirmClearDialog(
        context,
        title: l10n.wifi_turnOffTitle,
        message: l10n.wifi_turnOffMessage,
        confirmLabel: l10n.common_save,
        warning: true,
      );
      if (!confirmed || !mounted) return false;
    }
    try {
      if (ssid.isEmpty) {
        if (_ssidChanged) await _set('wifi.clear');
      } else {
        final newNetwork = _ssidChanged;
        if (newNetwork) await _set('wifi.ssid $ssid');
        // An empty password for a new network replaces the old one, which
        // the radio would use otherwise.
        if (newNetwork || password.isNotEmpty) {
          await _set('wifi.pwd $password');
        }
      }
      if (enabled != _savedEnabled) {
        await _set('wifi.enabled ${enabled ? 1 : 0}');
      }
    } on FormatException {
      if (mounted) {
        showDismissibleSnackBar(context, content: Text(l10n.wifi_saveRejected));
      }
      return false;
    }
    if (!mounted) return true;
    _password.clear();
    setState(() {
      _savedSsid = ssid;
      _savedEnabled = enabled;
      _rebootNeeded = true;
    });
    showDismissibleSnackBar(context, content: Text(l10n.wifi_saved));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final overTcp = context.select<MeshCoreConnector, bool>(
      (c) => c.isTcpTransportConnected,
    );
    return SaveToRadioPage(
      key: _page,
      title: l10n.wifi_title,
      hasChanges: _hasChanges,
      canSave: _ssidOver <= 0 && _passwordOver <= 0,
      onSave: _save,
      children: [
        const SizedBox(height: 8),
        if (_rebootNeeded)
          RebootToApplyCard(
            onRebooted: () => setState(() => _rebootNeeded = false),
          ),
        if (_loadFailed)
          ErrorRetryCard(
            message: l10n.wifi_loadFailed,
            retryLabel: l10n.common_retry,
            onRetry: _load,
          )
        else if (!_loaded) ...[
          if (!context.radioReadOnly)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
        ] else ...[
          MeshInfoCard(l10n.wifi_info),
          if (overTcp) ...[
            const SizedBox(height: 8),
            MeshInfoCard(l10n.wifi_overWifiWarning),
          ],
          const SizedBox(height: 8),
          _buildForm(context),
          const SizedBox(height: 8),
          MeshInfoCard(l10n.wifi_batteryInfo),
        ],
      ],
    );
  }

  Widget _buildForm(BuildContext context) {
    final l10n = context.l10n;
    final address = _address;
    return MeshCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.wifi),
            title: Text(l10n.wifi_title),
            subtitle: Text(
              address != null
                  ? l10n.wifi_connectedAs(
                      '$address:${WifiSettingsScreen.tcpPort}',
                    )
                  : l10n.wifi_notConnected,
            ),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                TextField(
                  controller: _ssid,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: l10n.wifi_network,
                    helperText: _ssid.text.isEmpty && _savedSsid.isNotEmpty
                        ? l10n.wifi_networkForget
                        : null,
                    helperMaxLines: 3,
                    errorText: _ssidOver > 0
                        ? l10n.nodeName_bytesOver(_ssidOver)
                        : null,
                  ),
                ),
                const SizedBox(height: 12),
                BackupPasswordField(
                  controller: _password,
                  label: l10n.login_password,
                  enabled: _ssid.text.isNotEmpty,
                  helperText: _passwordOver > 0
                      ? l10n.nodeName_bytesOver(_passwordOver)
                      : _ssidChanged || _savedSsid.isEmpty
                      ? l10n.wifi_passwordNew
                      : l10n.wifi_passwordKeep,
                  helperMaxLines: 3,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
