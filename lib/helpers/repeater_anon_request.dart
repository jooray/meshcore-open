import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../models/contact.dart';

/// What a repeater tells anyone about itself (ANON_REQ_TYPE_OWNER).
typedef RepeaterOwner = ({String name, String ownerInfo});

/// Sends one request that a repeater answers without a login and returns the
/// answer's text, or null when none came. Never retries: a repeater answers
/// only a few of these every 3 minutes, whoever asks.
///
/// Repeaters accept these only over a direct route, so a saved contact's path
/// is set to zero hops for the request and put back afterwards. For a key that
/// is not saved the radio uses zero hops itself
/// ([MeshCoreConnector.supportsAnonRequestToUnsaved]).
Future<Uint8List?> requestFromRepeaterWithoutLogin(
  MeshCoreConnector connector,
  Contact repeater, {
  required int requestType,
  Future<void>? cancel,
}) async {
  StreamSubscription<Uint8List>? subscription;
  Timer? timeout;
  final completer = Completer<Uint8List?>();
  // SENT replies of other commands can arrive meanwhile. Only an answer to
  // this request can carry one of their tags, so any of them may match.
  final sentTags = <int>{};
  final originalPath = Uint8List.fromList(repeater.path);
  final originalPathLength = repeater.pathLength;
  final changePath =
      originalPathLength != 0 &&
      connector.contacts.any((c) => c.publicKeyHex == repeater.publicKeyHex);
  var pathChangedForRequest = false;

  void complete(Uint8List? reply) {
    if (completer.isCompleted) return;
    timeout?.cancel();
    subscription?.cancel();
    completer.complete(reply);
  }

  void restartTimeout(Duration duration) {
    timeout?.cancel();
    timeout = Timer(duration, () => complete(null));
  }

  unawaited(cancel?.then((_) => complete(null)));

  try {
    if (changePath) {
      await connector.setContactPath(repeater, Uint8List(0), 0);
      pathChangedForRequest = true;
    }

    subscription = connector.receivedFrames.listen((frame) {
      if (frame.isEmpty || completer.isCompleted) return;

      final reader = BufferReader(frame);
      try {
        final cmd = reader.readByte();
        if (cmd == respCodeSent) {
          reader.skipBytes(1);
          sentTags.add(reader.readUInt32LE());
          final estimatedTimeoutMs = reader.readUInt32LE();
          restartTimeout(
            Duration(
              milliseconds: estimatedTimeoutMs > 0
                  ? estimatedTimeoutMs + 2000
                  : 10000,
            ),
          );
          return;
        }

        if (cmd == respCodeErr) {
          complete(null);
          return;
        }

        if (cmd != pushCodeBinaryResponse) return;

        reader.skipBytes(1);
        if (!sentTags.contains(reader.readUInt32LE())) return;
        reader.skipBytes(4); // The repeater's clock.
        complete(reader.readRemainingBytes());
      } catch (_) {
        complete(null);
      }
    });

    restartTimeout(const Duration(seconds: 10));
    await connector.sendFrame(
      buildSendAnonReqFrame(
        repeater.publicKey,
        requestType: requestType,
        pathHashWidth: connector.pathHashByteWidth,
      ),
    );
    return await completer.future;
  } catch (_) {
    return null;
  } finally {
    timeout?.cancel();
    unawaited(subscription?.cancel());
    // Always put the user's route back, whatever happened above. (The
    // connector ignores path writes while disconnected, so nothing can be
    // restored if the link dropped mid-request.)
    if (pathChangedForRequest) {
      try {
        if (originalPathLength < 0) {
          await connector.clearContactPath(repeater);
        } else {
          await connector.setContactPath(
            repeater,
            originalPath,
            originalPathLength,
            pathHashWidth: repeater.pathHashWidth,
          );
        }
      } catch (_) {
        // Best effort; the original path is still in the contact store.
      }
    }
  }
}

final RegExp _validRegion = RegExp(r'^[a-z0-9-]{1,30}$');

/// Region names in a repeater's ANON_REQ_TYPE_REGIONS answer; anything that is
/// not a plain region name (the `*` wildcard, junk) is left out.
Set<String> parseRepeaterRegions(Uint8List reply) => utf8
    .decode(reply, allowMalformed: true)
    .replaceAll('\x00', '')
    .split(',')
    .map((name) => name.trim())
    .where(_validRegion.hasMatch)
    .toSet();

// C0/C1 controls and the bidi marks that can reorder the text around them.
final RegExp _unsafeCharacters = RegExp(
  '[\\u0000-\\u001F\\u007F-\\u009F\\u200E\\u200F'
  '\\u2028-\\u202E\\u2066-\\u2069\\uFFFD]',
);

/// Parses "name\nowner info" from an ANON_REQ_TYPE_OWNER answer. The text is
/// whatever the repeater's operator typed, so control characters are dropped.
/// Null when there is no usable name.
RepeaterOwner? parseRepeaterOwner(Uint8List reply) {
  final lines = utf8
      .decode(reply, allowMalformed: true)
      .split('\x00')
      .first
      .split('\n')
      .map((line) => line.replaceAll(_unsafeCharacters, '').trim())
      .toList();
  // As long as the radio stores in a contact.
  final name = utf8.encode(lines.first);
  if (name.isEmpty) return null;
  return (
    name: utf8.decode(
      name.sublist(0, utf8BoundaryLength(name, maxNameSize - 1)),
    ),
    ownerInfo: lines.skip(1).where((line) => line.isNotEmpty).join('\n'),
  );
}
