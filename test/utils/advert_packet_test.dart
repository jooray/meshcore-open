import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/utils/advert_packet.dart';

Future<Uint8List> _packet({
  int route = 1,
  List<int> path = const [],
  List<int>? appData,
}) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(List.filled(32, 7));
  final publicKey = (await keyPair.extractPublicKey()).bytes;
  const timestamp = [1, 2, 3, 4];
  final data = appData ?? [0x80 | advTypeRoom, ...'Hut'.codeUnits];
  final signature = await Ed25519().sign([
    ...publicKey,
    ...timestamp,
    ...data,
  ], keyPair: keyPair);
  return Uint8List.fromList([
    payloadTypeADVERT << 2 | route,
    if (route == 0 || route == 3) ...[9, 9, 9, 9],
    path.length,
    ...path,
    ...publicKey,
    ...timestamp,
    ...signature.bytes,
    ...data,
  ]);
}

void main() {
  test(
    'reads the signed name and type past path and transport codes',
    () async {
      for (final packet in [
        await _packet(),
        await _packet(route: 0, path: [1, 2, 3]),
      ]) {
        final identity = await readAdvertPacket(packet);
        expect(identity!.name, 'Hut');
        expect(identity.type, advTypeRoom);
        expect(identity.publicKey, hasLength(pubKeySize));
      }
    },
  );

  test('skips the location in front of the name', () async {
    final identity = await readAdvertPacket(
      await _packet(
        appData: [0x90 | advTypeRepeater, ...List.filled(8, 5), 65],
      ),
    );
    expect(identity!.name, 'A');
    expect(identity.type, advTypeRepeater);
  });

  test('rejects changed, cut short and other packets', () async {
    final packet = await _packet();
    expect(await readAdvertPacket(Uint8List.fromList(packet)..last ^= 1), null);
    for (var length = 0; length < packet.length; length += 7) {
      expect(await readAdvertPacket(packet.sublist(0, length)), null);
    }
    expect(await readAdvertPacket(Uint8List.fromList(packet)..[0] = 1), null);
    expect(
      await readAdvertPacket(Uint8List(120)..fillRange(0, 120, 255)),
      null,
    );
  });
}
