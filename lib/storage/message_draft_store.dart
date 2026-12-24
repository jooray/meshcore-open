import '../utils/coalesced_writes.dart';
import 'prefs_manager.dart';

/// Unsent text of each chat, per radio. A chat is named by its contact's
/// public key or its channel's id (derived from the PSK), so a draft follows
/// the channel and not its slot on the radio.
///
/// Typing is saved shortly after it happens; an emptied draft is deleted at
/// once, so a sent message cannot come back as a draft.
class MessageDraftStore {
  static const String _keyPrefix = 'message_draft_';

  String publicKeyHex = '';
  set setPublicKeyHex(String value) =>
      publicKeyHex = value.length > 10 ? value.substring(0, 10) : '';

  final CoalescedWrites _writes = CoalescedWrites();

  /// Text typed since the last write, by storage key.
  final Map<String, String> _unsaved = {};

  /// Storage key of a contact's draft under the current radio, or null when
  /// no radio is known.
  String? contactKey(String contactKeyHex) => publicKeyHex.isEmpty
      ? null
      : '$_keyPrefix${publicKeyHex}_contact_$contactKeyHex';

  /// Storage key of a channel's draft under the current radio, or null when
  /// no radio is known or the channel has no key.
  String? channelKey(String? channelId) =>
      publicKeyHex.isEmpty || channelId == null
      ? null
      : '$_keyPrefix${publicKeyHex}_channel_$channelId';

  /// The draft saved under [key]; empty when there is none.
  String load(String key) =>
      _unsaved[key] ?? PrefsManager.instance.getString(key) ?? '';

  /// Keeps [text] under [key]. Blank text removes the draft.
  void save(String key, String text) {
    if (text.trim().isEmpty) {
      remove(key);
      return;
    }
    _unsaved[key] = text;
    _writes.schedule(key, () async {
      final latest = _unsaved.remove(key);
      if (latest != null) await PrefsManager.instance.setString(key, latest);
    });
  }

  void remove(String? key) {
    if (key == null) return;
    _unsaved.remove(key);
    _writes.cancel(key);
    final prefs = PrefsManager.instance;
    if (prefs.containsKey(key)) prefs.remove(key);
  }

  Future<void> flush() => _writes.flush();

  Future<void> flushKey(String key) => _writes.flushKey(key);
}
