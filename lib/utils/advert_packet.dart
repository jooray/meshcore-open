import 'dart:convert';
import 'dart:typed_data';

import '../connector/meshcore_protocol.dart';
import '../connector/raw_packet.dart';
import 'advert_signature.dart';

/// Who an advert packet (legacy `meshcore://<hex>` link) belongs to.
class AdvertIdentity {
  final Uint8List publicKey;
  final String name;

  /// `advType*`.
  final int type;

  const AdvertIdentity({
    required this.publicKey,
    required this.name,
    required this.type,
  });
}

/// The firmware signs and reads no more app data than this
/// (`MAX_ADVERT_DATA_SIZE` in MeshCore.h).
const int _maxAdvertDataSize = 32;

const int _routeTransportFlood = 0;
const int _routeTransportDirect = 3;

/// Reads a raw advert [packet], or returns null when it is not an advert or
/// its signature does not verify. The radio repeats the check on import; it is
/// done here so the name shown before adding is the one the node signed.
Future<AdvertIdentity?> readAdvertPacket(Uint8List packet) async {
  try {
    final reader = BufferReader(packet);
    final header = reader.readByte();
    if ((header >> 2) & 0x0F != payloadTypeADVERT) return null;
    final routeType = header & 0x03;
    if (routeType == _routeTransportFlood ||
        routeType == _routeTransportDirect) {
      reader.skipBytes(4);
    }
    reader.skipBytes(decodePathByteLen(reader.readByte()));
    var payload = reader.readRemainingBytes();
    const maxPayload = advertSignedHeaderLen + _maxAdvertDataSize;
    if (payload.length <= advertSignedHeaderLen) return null;
    if (payload.length > maxPayload) payload = payload.sublist(0, maxPayload);
    if (!await verifyAdvertSignature(payload)) return null;

    final data = BufferReader(payload.sublist(advertSignedHeaderLen));
    final flags = data.readByte();
    if (flags & 0x10 != 0) data.skipBytes(8); // location
    if (flags & 0x20 != 0) data.skipBytes(2); // feature 1
    if (flags & 0x40 != 0) data.skipBytes(2); // feature 2
    var name = Uint8List(0);
    if (flags & 0x80 != 0) {
      name = data.readRemainingBytes();
      final end = name.indexOf(0);
      if (end >= 0) name = name.sublist(0, end);
    }
    return AdvertIdentity(
      publicKey: payload.sublist(0, pubKeySize),
      name: utf8.decode(name, allowMalformed: true),
      type: flags & 0x0F,
    );
  } on RangeError {
    return null;
  }
}
