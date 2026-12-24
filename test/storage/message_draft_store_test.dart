import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meshcore_open/helpers/chat_draft.dart';
import 'package:meshcore_open/storage/message_draft_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';

const _radioA = 'aaaaaaaaaa012345';
const _radioB = 'bbbbbbbbbb012345';

MessageDraftStore _store([String radio = _radioA]) =>
    MessageDraftStore()..setPublicKeyHex = radio;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
  });

  test('keys are per radio, per chat and never per slot', () {
    final store = _store();
    final keys = {
      store.contactKey('x'),
      store.contactKey('y'),
      store.channelKey('x'),
      _store(_radioB).contactKey('x'),
    };
    expect(keys, hasLength(4));
    expect(keys, isNot(contains(null)));
    expect(store.channelKey(null), isNull);
    expect(MessageDraftStore().contactKey('x'), isNull);
  });

  test('a flushed draft is read by a new store, as after a restart', () async {
    final store = _store();
    final key = store.contactKey('x')!;
    store.save(key, 'half ');
    store.save(key, 'half written');
    expect(store.load(key), 'half written');
    expect(_store().load(key), isEmpty);

    await store.flush();
    expect(_store().load(key), 'half written');
  });

  test('typing is written without waiting for a flush', () async {
    final store = _store();
    final key = store.contactKey('x')!;
    store.save(key, 'typed');
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(_store().load(key), 'typed');
  });

  test('a write queued before the radio changed keeps its radio', () async {
    final store = _store();
    final key = store.contactKey('x')!;
    store.save(key, 'for A');
    store.setPublicKeyHex = _radioB;
    await store.flush();
    expect(store.load(store.contactKey('x')!), isEmpty);
    expect(_store().load(key), 'for A');
  });

  test('blank text and remove delete at once, also a queued write', () async {
    final store = _store();
    final key = store.contactKey('x')!;
    for (final delete in [
      () => store.save(key, '  \n'),
      () => store.remove(key),
    ]) {
      store.save(key, 'saved');
      await store.flush();
      store.save(key, 'queued');
      delete();
      expect(_store().load(key), isEmpty);
      await store.flush();
      expect(_store().load(key), isEmpty);
    }
  });

  group('ChatDraft', () {
    test('restores, saves on close and forgets an emptied field', () async {
      final store = _store();
      final key = store.contactKey('x')!;
      final first = TextEditingController();
      final draft = ChatDraft(store, key, first);
      first.text = 'later';
      draft.dispose();
      first.dispose();
      await store.flush();

      final second = TextEditingController();
      final restored = ChatDraft(_store(), key, second);
      expect(second.text, 'later');
      expect(second.selection.baseOffset, 5);
      second.clear();
      expect(_store().load(key), isEmpty);
      restored.dispose();
      second.dispose();
    });

    test('does not replace text another flow put in the field', () {
      final store = _store();
      final key = store.contactKey('x')!;
      store.save(key, 'draft');
      final controller = TextEditingController(text: 'prefilled');
      final draft = ChatDraft(store, key, controller);
      expect(controller.text, 'prefilled');
      draft.dispose();
      controller.dispose();
    });

    test('closing after the chat was deleted writes nothing back', () async {
      final store = _store();
      final key = store.contactKey('x')!;
      final controller = TextEditingController();
      final draft = ChatDraft(store, key, controller);
      controller.text = 'typed';
      store.remove(key);
      draft.dispose();
      controller.dispose();
      await store.flush();
      expect(_store().load(key), isEmpty);
    });

    test('a chat uncovered again drops text sent from the copy on top', () {
      final store = _store();
      final key = store.contactKey('x')!;
      final below = TextEditingController();
      final belowDraft = ChatDraft(store, key, below);
      below.text = 'hello';
      final above = TextEditingController();
      final aboveDraft = ChatDraft(store, key, above);
      expect(above.text, 'hello');
      above.clear();
      aboveDraft.dispose();
      belowDraft.reload();
      expect(below.text, isEmpty);
      belowDraft.dispose();
      above.dispose();
      below.dispose();
    });
  });
}
