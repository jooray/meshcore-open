import 'dart:async';

import 'package:flutter/widgets.dart';

import '../storage/message_draft_store.dart';

/// Keeps a chat's message box and its saved draft in step.
class ChatDraft {
  /// Fills [controller] with the draft saved under [key], unless it already
  /// holds text, and saves what is typed from then on.
  ChatDraft(this._store, this._key, this._controller) {
    if (_controller.text.isEmpty) reload();
    _lastText = _controller.text;
    _controller.addListener(_onChanged);
  }

  final MessageDraftStore _store;
  final String _key;
  final TextEditingController _controller;
  String _lastText = '';

  /// Takes over a draft that the same chat, opened a second time on top of
  /// this one, changed or sent.
  void reload() {
    final saved = _store.load(_key);
    final current = _controller.text;
    if (saved == current || (saved.isEmpty && current.trim().isEmpty)) return;
    _controller.value = TextEditingValue(
      text: saved,
      selection: TextSelection.collapsed(offset: saved.length),
    );
  }

  /// Call before the controller is disposed.
  void dispose() {
    _controller.removeListener(_onChanged);
    unawaited(_store.flushKey(_key));
  }

  // Also runs for cursor moves.
  void _onChanged() {
    final text = _controller.text;
    if (text == _lastText) return;
    _lastText = text;
    _store.save(_key, text);
  }
}
