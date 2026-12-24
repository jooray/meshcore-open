import 'channel_qr.dart';
import 'contact_qr.dart';

/// Far above the longest valid link: an advert packet is 342 hex digits, a
/// channel or contact link less than that.
const int maxMeshCoreLinkLength = 2048;

/// A `meshcore://` link that names something to add: exactly one of the two
/// is set.
class MeshCoreLink {
  final ScannedChannel? channel;
  final ScannedContact? contact;

  const MeshCoreLink._({this.channel, this.contact});
}

bool hasMeshCoreScheme(String link) =>
    link.trimLeft().toLowerCase().startsWith('meshcore:');

/// Returns null when [link] is not a channel or contact link this app can add.
MeshCoreLink? parseMeshCoreLink(String link) {
  if (link.length > maxMeshCoreLinkLength) return null;
  final channel = parseChannelQr(link);
  if (channel != null) return MeshCoreLink._(channel: channel);
  final contact = parseContactQr(link);
  if (contact != null) return MeshCoreLink._(contact: contact);
  return null;
}
