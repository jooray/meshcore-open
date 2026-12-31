import 'dart:typed_data';

/// Parsed result of an official MeshCore channel QR / link:
/// `meshcore://channel/add?name=<name>&secret=<32 hex chars>`, optionally
/// with `&region_scope=<region>`.
class ScannedChannel {
  /// Channel name as encoded in the link; never empty.
  final String name;

  /// 16-byte channel secret.
  final Uint8List psk;

  /// Region to send in, without a leading `#`; null when the link has none or
  /// one that is not a region name this app can store.
  final String? region;

  const ScannedChannel({required this.name, required this.psk, this.region});
}

const int _channelSecretBytes = 16;

/// The region names Regions accepts, see `region_management_screen.dart`.
final RegExp _regionName = RegExp(r'^[a-z0-9-]{1,30}$');

/// Channel link that [parseChannelQr] and the official app read. It carries
/// the channel's secret, so never log it.
String buildChannelQrLink({
  required String name,
  String? pskHex,
  Uint8List? psk,
  String? region,
}) {
  final secret =
      pskHex ??
      [for (final byte in psk!) byte.toRadixString(16).padLeft(2, '0')].join();
  final base =
      'meshcore://channel/add?name=${Uri.encodeComponent(name)}&secret=$secret';
  if (region != null && region.isNotEmpty) {
    return '$base&region_scope=${Uri.encodeComponent(_withoutHash(region))}';
  }
  return base;
}

String _withoutHash(String region) =>
    region.startsWith('#') ? region.substring(1) : region;

/// Returns null when [data] is not a recognizable MeshCore channel QR/link.
ScannedChannel? parseChannelQr(String data) {
  final trimmed = data.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'meshcore') return null;

  final normalizedPath = '${uri.host}${uri.path}'.toLowerCase().replaceAll(
    RegExp(r'^/+|/+$'),
    '',
  );
  if (normalizedPath != 'channel/add') return null;

  // Decoding throws on malformed percent-encoding (e.g. `name=%FF`); the
  // scanner calls this from its validator, so treat that as not a channel QR.
  final Map<String, String> params;
  try {
    params = uri.queryParameters;
  } on FormatException {
    return null;
  }
  final name = (params['name'] ?? '').trim();
  if (name.isEmpty) return null;

  final psk = _tryHexDecode(params['secret'] ?? '');
  if (psk == null || psk.length != _channelSecretBytes) return null;

  final region = _withoutHash((params['region_scope'] ?? '').trim());
  return ScannedChannel(
    name: name,
    psk: psk,
    region: _regionName.hasMatch(region) ? region : null,
  );
}

/// Local hex decoder so this util stays pure-Dart; see `contact_qr.dart`.
Uint8List? _tryHexDecode(String hex) {
  if (hex.isEmpty || hex.length.isOdd) return null;
  final bytes = Uint8List(hex.length ~/ 2);
  for (int i = 0; i < bytes.length; i++) {
    final high = _hexDigit(hex.codeUnitAt(i * 2));
    final low = _hexDigit(hex.codeUnitAt(i * 2 + 1));
    if (high == null || low == null) return null;
    bytes[i] = (high << 4) | low;
  }
  return bytes;
}

int? _hexDigit(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30;
  if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10;
  if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10;
  return null;
}
