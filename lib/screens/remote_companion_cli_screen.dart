import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../helpers/snack_bar_builder.dart';
import '../helpers/utf8_length_limiter.dart';
import '../l10n/l10n.dart';
import '../models/contact.dart';
import '../services/repeater_command_service.dart';
import '../theme/mesh_theme.dart';
import '../utils/radio_guard.dart';
import '../widgets/confirm_clear_dialog.dart';
import '../widgets/radio_disconnected_banner.dart';

/// Command line of another person's companion radio, over the mesh. That radio
/// runs a command only if its owner allowed this contact to; otherwise it
/// stays silent. Nothing here is stored or shown in the chat.
class RemoteCompanionCliScreen extends StatefulWidget {
  const RemoteCompanionCliScreen({super.key, required this.contact});

  final Contact contact;

  @override
  State<RemoteCompanionCliScreen> createState() =>
      _RemoteCompanionCliScreenState();
}

enum _EntryKind { command, reply, error, info }

class _RemoteCompanionCliScreenState extends State<RemoteCompanionCliScreen> {
  // Read-only commands every companion answers.
  static const _quickCommands = ['ver', 'board', 'get name', 'get radio'];

  // The radio restarts or turns off before it could answer these.
  static const _powerCommands = {'reboot', 'poweroff', 'shutdown'};

  // The reply tag ("A1|") takes part of the text.
  static const _maxCommandBytes = maxTextPayloadBytes - 3;

  final _commandController = TextEditingController();
  final _commandFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final List<(_EntryKind, String)> _history = [];
  late final RepeaterCommandService _commandService;
  late final StreamSubscription<Uint8List> _frames;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final connector = context.read<MeshCoreConnector>();
    _commandService = RepeaterCommandService(
      connector,
      // Differs between two visits, so a late reply to an earlier one is not
      // taken for an answer here.
      prefixSeed: DateTime.now().millisecondsSinceEpoch,
      textType: txtTypeCliCommand,
    );
    _frames = connector.receivedFrames.listen(_onFrame);
  }

  @override
  void dispose() {
    _frames.cancel();
    _commandService.dispose();
    _commandController.dispose();
    _commandFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onFrame(Uint8List frame) {
    if (frame.isEmpty ||
        (frame[0] != respCodeContactMsgRecv &&
            frame[0] != respCodeContactMsgRecvV3)) {
      return;
    }
    final parsed = parseContactMessageText(frame);
    if (parsed == null || parsed.textType != txtTypeCliData) return;
    final key = widget.contact.publicKey;
    if (!listEquals(parsed.senderPrefix, key.sublist(0, 6))) return;
    _commandService.handleResponse(widget.contact, parsed.text);
  }

  Contact _liveContact(MeshCoreConnector connector) =>
      connector.getContactByPubKeyHex(widget.contact.publicKeyHex) ??
      widget.contact;

  Future<void> _send([String? quickCommand]) async {
    final command = (quickCommand ?? _commandController.text).trim();
    if (command.isEmpty || _sending || !ensureRadioConnected(context)) return;
    final l10n = context.l10n;
    final connector = context.read<MeshCoreConnector>();
    final contact = _liveContact(connector);
    final power = _powerCommands.contains(command.toLowerCase());
    if (power) {
      final confirmed = await showConfirmClearDialog(
        context,
        title: l10n.remoteCli_powerTitle(command),
        message: l10n.remoteCli_powerMessage(contact.displayName),
        confirmLabel: command,
      );
      if (!confirmed || !mounted) return;
    }
    setState(() {
      _sending = true;
      _history.add((_EntryKind.command, command));
    });
    if (quickCommand == null) _commandController.clear();
    _scrollToEnd();

    (_EntryKind, String) result;
    try {
      if (power) {
        await connector.preparePathForContactSend(contact);
        await _commandService.sendUnansweredLine(contact, command);
        result = (_EntryKind.info, l10n.remoteCli_sentNoReply);
      } else {
        // One attempt: repeating a command could run it twice.
        final reply = await _commandService.sendCommand(
          contact,
          command,
          retries: 1,
        );
        result = (_EntryKind.reply, reply.isEmpty ? 'OK' : reply);
      }
    } on Exception catch (error) {
      result = (_EntryKind.error, l10n.repeater_cliCommandError('$error'));
    } catch (_) {
      // The service reports a timeout with a plain string.
      result = (_EntryKind.error, l10n.remoteCli_noAnswer(contact.displayName));
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _history.add(result);
    });
    _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _copyTranscript() async {
    final text = [
      for (final (kind, text) in _history)
        kind == _EntryKind.command ? '> $text' : text,
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showDismissibleSnackBar(
      context,
      content: Text(context.l10n.repeater_cliTranscriptCopied),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final connector = context.watch<MeshCoreConnector>();
    final unsupported =
        connector.isConnected && !connector.supportsRemoteCompanionCli;
    final ready = connector.isConnected && !unsupported;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.remoteCli_title),
            Text(
              _liveContact(connector).displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.repeater_cliCopyTranscript,
            icon: const Icon(Icons.copy_outlined),
            onPressed: _history.isEmpty ? null : _copyTranscript,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const RadioDisconnectedBanner(),
            Expanded(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    l10n.remoteCli_intro,
                    style: TextStyle(
                      fontSize: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (unsupported) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.settings_requiresFirmware('v1.18'),
                      style: TextStyle(fontSize: 14, color: scheme.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final command in _quickCommands)
                        ActionChip(
                          label: Text(
                            command,
                            style: MeshTheme.mono(fontSize: 13),
                          ),
                          onPressed: ready && !_sending
                              ? () => _send(command)
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final (kind, text) in _history)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: SelectableText(
                        kind == _EntryKind.command ? '> $text' : text,
                        style: MeshTheme.mono(
                          fontSize: 14,
                          color: switch (kind) {
                            _EntryKind.command => scheme.primary,
                            _EntryKind.reply => scheme.onSurface,
                            _EntryKind.error => scheme.error,
                            _EntryKind.info => scheme.onSurfaceVariant,
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_sending) const LinearProgressIndicator(minHeight: 3),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commandController,
                      focusNode: _commandFocusNode,
                      enabled: ready,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: MeshTheme.mono(fontSize: 15),
                      inputFormatters: const [
                        Utf8LengthLimitingTextInputFormatter(_maxCommandBytes),
                      ],
                      decoration: InputDecoration(
                        hintText: l10n.repeater_enterCommandHint,
                        prefixText: '> ',
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) {
                        _send();
                        _commandFocusNode.requestFocus();
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: l10n.repeater_cliSend,
                    icon: const Icon(Icons.send),
                    onPressed: ready && !_sending ? _send : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
