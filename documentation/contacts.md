# Contacts

## Overview

The Contacts screen is the primary hub for managing mesh nodes your radio has a relationship with. A "contact" is any node whose cryptographic advertisement has been received — it can be a chat user, repeater, room server, or sensor.

## How to Access

- QuickSwitchBar tab 1 (middle) from the Chats or Map screens ([Chats](navigation.md#chats) is shown first after connecting)
- Back navigation from Chat or Settings screens

## Contact Types

| Type | Avatar Color | Icon | Description |
|---|---|---|---|
| Chat | Blue | Initials / emoji | Another user's mesh radio |
| Repeater | Amber | Cell tower | A mesh repeater/relay node |
| Room | Magenta | Meeting room | A room server for group chat |
| Sensor | Teal | Sensors | A sensor device |

## Contact List

Each contact is displayed as a list tile showing:

- **Avatar**: Color-coded circle with type icon (or first emoji of the contact's name if it starts with one)
- **Name**: Contact name on its own line, wrapping to a second line if it's long
- **Favorite star**: Amber star icon after the name if favorited
- **Location pin**: Grey pin icon after the name if the contact has GPS coordinates
- **Key prefix**: The contact's routing hash (public-key prefix) in a small badge, for matching against hops in paths
- **Path label**: "Direct", "N hops", or "Flood" (with forced variants if a path override is active)
- **Last seen**: Relative time at the end of the second line ("recently", "~ 5 min.", "~ 2 hours", "~ 3 days"). It shows whichever is most recent: the last advertisement or telemetry location update, or for chat contacts the last message
- **Unread badge**: Red pill with count at the right edge (if unread messages exist)
- **Manage button**: Shield icon at the right edge for repeaters and rooms

The **Discovered nearby** row at the top of the list opens the Discovery screen and scrolls with the list.

Pull-to-refresh re-fetches the full contact list from the device. Telemetry locations survive the refresh until the node sends a newer advert.

## Search and Filter

A toolbar at the top provides:

**Search**: Matches a contact's name or [custom name](#custom-names), or a public-key hex prefix when the name does not. Names ignore case, accents and separators, so `zrepeater`, `z repeater` and `Z_Repeater` all find `z-repeater`. Initials (`bb` for Big Brother) and a single typo match too. Exact and prefix hits come first, then a word start, a substring, a looser match, and finally a key prefix. Within a group the selected sort still applies. Debounced at 300ms.

**Sort options**:
- Latest Messages (by most recent message)
- Heard Recently (by last seen / last message)
- A–Z (alphabetical, the default)

Favorites come first in every sort.

**Filter options**:
- All, Favorites, Users, Repeaters, Room Servers, Unread Only

## Custom Names

Long-press a contact (or a discovered node) and choose **Custom name** to give it a name of your own, for example when a node advertises itself with a cryptic number. In a chat it is also in **Contact Info**.

- The custom name is shown wherever the app shows the contact: lists, chat titles, room posts, notifications, the map, routes and path traces, neighbours, and repeater screens. Search finds both names.
- The original name stays visible in the long-press menu, in Contact Info, on the map details sheet, and on the repeater's Device Info page. **Use original name** in the dialog, or saving an empty name, removes the custom one.
- It is stored in the app for the connected radio only and is never sent. Mentions, shared contacts, copied adverts, exports and the radio's own contact list keep the original name. The mention list finds a contact by its custom name but inserts the original one, because that is the name others know.
- Names in channel messages are not replaced: a channel message carries only text, so it does not prove which node wrote it.
- It survives a contact refresh, a new advert with another name, and removing and adding the contact again. Backups include it under **Per-Contact Settings**.

## Contact Groups

Groups are a client-side organizational feature for grouping contacts.

- **Create a group**: Tap the group dropdown → "+" icon → enter name → add members → Save
- **Edit a group**: Group dropdown → pencil icon next to the group
- **Delete a group**: Group dropdown → trash icon next to the group
- **Filter by group**: Select a group from the dropdown to show only its members

Groups are stored per radio identity (scoped by public key).

The group editor lists **Current members (N)** first, each with a remove button. Below it, **Add contacts** has a search field and lists only contacts that are not members yet; tap a row or its add button to add it. Changes apply when you tap Save. Removing a member only changes the group; the contact stays on the radio.

**Validation rules**: Group names cannot be empty, cannot be "all" (reserved, case-insensitive), and must be unique (case-insensitive). Creating a new group automatically selects it as the active filter.

## Tap Actions

| Contact Type | Action on Tap |
|---|---|
| Chat / Sensor | Opens ChatScreen for direct messaging |
| Repeater | Shows password login dialog → opens RepeaterHubScreen |
| Room | Shows password login dialog → opens ChatScreen for room chat |

## Contact Actions

Long-press or right-click a contact to open its actions. The same list, with the same names and order, is in the chat's **⋮** menu and in the map's node **Details** sheet; each place leaves out what makes no sense there (Open Chat inside the chat, Contact Info and Show on map in the map's Details).

| Action | Availability | Description |
|---|---|---|
| Open Chat | Chat, sensor | Opens the chat |
| Join Room | Rooms | Login dialog → room chat |
| Manage Repeater | Repeaters | Login dialog → RepeaterHubScreen |
| Room Server Management | Rooms | Login dialog → RepeaterHubScreen (management mode) |
| Contact Info | All types | Type, path, location, last seen and public key |
| Show on map | Contacts with a location | Opens the map centred on the contact |
| Routing | Saved contacts | Opens the routing sheet |
| Path Trace | Repeaters and rooms; chat/sensor only with a known path | Opens PathTraceMapScreen. With no known hops, a repeater or room is traced directly (a ping) |
| Telemetry | Saved contacts | Opens the Telemetry screen. A repeater or room may only answer after you have logged in to it |
| Add/Remove Favorite | Saved contacts | Toggles the favorite flag |
| Copy contact to Clipboard | Saved contacts | Requests advert from device → copies `meshcore://<hex>` URI to clipboard |
| Share contact by advert | Saved contacts | Broadcasts the contact's advertisement one hop |
| Remove from contacts | Saved contacts | Confirmation dialog → removes from device and deletes its chat history and [saved telemetry replies](repeater-management.md#saved-replies-and-storage), unless **Keep chat history** is chosen. If auto-add is on for that type, the radio adds it back the next time it advertises; the dialog warns about this |

Without a radio, only Open Chat, Contact Info, Show on map and Routing stay enabled. Nodes that were heard but not added have no saved-contact actions.

## Selecting Several Contacts

Long-press a contact and choose **Select contacts**. While selecting, tapping or long-pressing a row toggles it, and the back button or ✕ clears the selection. Search, filters, sort and groups keep working, and picked contacts stay picked when they no longer match. Connecting to another radio clears the selection.

The selection bar offers:

- **Select all**: adds the contacts currently listed, so only the matches of the search, filter and group.
- **Export to JSON**: writes `meshcore_contacts.json` in the [discovered contacts format](#export-and-import-discovered-contacts), which **Import discovered contacts** reads on any radio. The file holds each contact's public key, name, type, advertised GPS position and last advert time. Favorite marks, telemetry permissions, message times, routing paths and positions learned from telemetry are left out, and there are no private keys or passwords in it. Works offline.
- **Remove from contacts**: after a confirmation, removes the contacts from the radio one at a time. The dialog names the favorites among them, warns when the radio auto-adds one of the types, and has the same **Keep chat history** option as removing one contact. The app bar shows the progress. If the radio stops answering, the rest stay and a message says how many were removed.

## Last Advert Path

Long-press a contact, or a node on the Discovered Contacts screen, and choose **Last Advert Path** to see how its last advert reached your radio: when it was heard (by the radio's clock) and every repeater it passed, starting at the node. Hops are matched to known nodes like on the packet path page of a message, with the same map and path trace buttons. **Heard directly** means no repeater was in between.

This is the way the advert came in, not the route your radio uses for sending. The radio itself keeps the record, so it also covers adverts heard while the app was closed, but only for the 16 nodes heard most recently and only until it restarts. When it has no record, the page says so. Requires a connected radio with firmware v1.7.1 or newer; before v1.14 the radio does not record paths with 2- or 3-byte IDs correctly.

## App Bar Menus

The Contacts screen has a single **three-dot overflow menu** (`⋮`) in the app bar:

- Add Contact — opens the Add Contact page
- My code — shows your own QR code for others to scan (works offline for the last radio)
- Discovered Contacts — opens the DiscoveryScreen
- Bookmarks — opens the Bookmarks screen showing all saved messages
- *(divider)*
- Zero-Hop Advert — broadcasts your advertisement to immediately adjacent nodes
- Flood Advert — broadcasts across the full mesh network
- Copy Advert to Clipboard — copies your `meshcore://<hex>` URI for sharing externally
- *(divider)*
- Disconnect — disconnects from the device
- Settings — opens the Settings screen

A **floating action button** (person-add icon) also opens the Add Contact page.

## Adding Contacts

### Automatic (Passive)
When the radio hears an advertisement, the contact appears automatically if auto-add is enabled for that type (configurable in Settings → Contact Settings).

### Add Contact Page (Manual, Clipboard, Discovered, QR)
Open **Add Contact** from the Contacts overflow menu or the person-add floating action button.

- **Manual entry**: Pick the **Contact Type** (Chat, Repeater, Room, or Sensor), enter a **Name**, paste or enter the 64-character hex **Public Key** (leading/trailing whitespace and an optional `0x` prefix are handled automatically), and tap the checkmark (`✓`) to save.
- **Add Contact from Clipboard**: Imports `meshcore://` contact URIs and `<PUBKEY:TYPE:NAME>` chat share tokens directly, or detects a bare 64-hex-char public key and fills the Public Key field so you can pick the type, enter a name, and save.
  On web, if the browser refuses clipboard access, a message asks you to allow it in the browser and try again.
- **Add from Discovered Contacts**: Opens the Discovered Contacts screen.
- **Scan QR Code**: Opens the QR scanner.
- **My code**: Shows your own QR code, so the other person can add you.

### Import from Discovered Contacts
Overflow menu → "Discovered Contacts". Shows nodes heard passively that haven't been added yet. Tap to immediately import (no confirmation dialog), or long-press for more options (Copy URI, [Last Advert Path](#last-advert-path), Delete). The Discovery screen has its own search bar, type filters (Users, Repeaters, Rooms), and sort options (Heard recently, A-Z, Fewest hops). Its overflow menu has **Export discovered contacts**, **Import discovered contacts**, and "Delete All".

Each row shows the node type, how many repeaters its last advert passed (**Direct** when your radio heard the node itself), and the short public key. **Fewest hops** puts the closest nodes first and nodes with an unknown hop count last. When the same advert arrives several ways, the shortest one counts. The count is unknown for imported nodes, for contacts you removed, and for nodes heard before this was added, until their next advert. It is not saved into the contact: adding a node works the same as before.

### Scan for Nearby Nodes

On the Discovered Contacts screen, tap the radar icon (**Scan for nearby nodes**; on Repeaters Heard and Packets Heard, from Radio Stats, it is in the menu at the top) to ask nodes within direct radio range to identify themselves, instead of waiting for their next advert. The radar icon appears only while connected to firmware with version code 8 or newer (v1.10); in those menus the item is disabled otherwise.

- Repeaters and sensors answer. Room servers and companions usually don't.
- Results appear live for about 12 seconds, sorted by signal. Each shows the node type, signal strength, how well the node heard you ("they heard us at … dB"), and either **Already in contacts** or an add button.
- A node you haven't heard an advert from yet is added with a placeholder name; its real name appears after its next advert.
- Repeaters limit how often they reply. If nothing answers, wait a minute and tap **Scan again**.
- Repeaters that answer are also listed on Repeaters Heard, and answers help it name repeaters that share an ID.

A repeater also has **Get name and owner**. It asks that repeater, without logging in, for its name, the owner info its operator set, and the regions it forwards. If you then add the repeater, it is saved with this name instead of the placeholder one.

- The questions are sent only when you tap, one repeater at a time and without retries. The repeater needs firmware v1.12 or newer and answers at most 4 such questions every 3 minutes, counting everyone who asks. One tap uses two of them.
- For a repeater that is not in your contacts, your own radio needs firmware v1.18 or newer. With older firmware, add the repeater first.
- The route of a saved repeater is set to direct while it is being asked and then put back.

### Export and Import Discovered Contacts

Use the Discovered Contacts overflow menu to move the list of heard-but-not-added nodes between devices or radios.

- **Export discovered contacts** writes `meshcore_discovered_contacts.json`. On desktop a save dialog opens; on mobile the OS share sheet opens. The file holds each node's public key, name, type, flags, GPS position, timestamps, and its last advert packet. It contains no private keys, routing paths or hop counts (paths and hop counts are only valid from the radio that learned them). On web the file downloads.
- **Import discovered contacts** opens a file picker for a `.json` export (up to 2 MB) and requires a connected radio; imports go to that radio's discovered list. Nodes already in your contact list or discovered list, duplicates within the file, and your own node are skipped. Entries that can't be read (for example a public key that isn't 32 bytes) are skipped individually instead of failing the whole file. Imported nodes get no routing path, and future timestamps are clamped to now. When discovered-contact eviction is on, the list is trimmed back to its limit afterwards. A snackbar reports how many were imported, skipped, and unreadable, or that the file isn't a discovered-contacts export.
- Imported nodes go into the discovered list of the radio you're connected to. When eviction of discovered contacts is on, the list is trimmed back to the 500 most recently seen nodes the next time it loads.

### Open a MeshCore link

On Android, iOS and macOS, opening a `meshcore://` link in a browser or another app, or scanning such a QR code with the phone's camera, opens MeshCore Open. If other apps handle these links too, the system may ask which one to use, or pick one itself (iOS). It reads:

- contact links: `meshcore://contact/add?name=…&public_key=…&type=…` and the older `meshcore://<hex advert>`
- channel links: `meshcore://channel/add?name=…&secret=…` (see [Channels](channels.md#adding-a-channel))

A link never adds anything by itself. The app shows what the link holds and asks; you confirm with **Add**. For an advert link the signature is checked first, so the name is the one the node signed. A contact or channel you already have is left unchanged.

- **No radio connected:** the button is **Connect**. After you connect, the app asks about the link again, for up to 10 minutes.
- **Radio still loading** its channels or contacts: **Add** becomes available when that ends.
- **A dialog, sheet or menu is open:** the question comes after you close it. If several links arrive meanwhile, only the last one is asked about.
- **Damaged or oversized links** show "This MeshCore link is not valid".

Windows, Linux and the web version do not open these links. Scan the QR code from a picture there, or add the contact from the clipboard.

### Import from a QR Code

Choose **Scan QR Code** from the Add Contact page. Allow camera access and scan a compatible contact QR code, or use **Scan QR from Gallery** (the picture button in the app bar) to import a QR code from a saved picture. Contact QR import is separate from community QR scanning; use Channels for community codes.

How each platform reads QR codes:

| Platform | Camera | Saved picture |
|---|---|---|
| Android | Yes | Scanner plugin (ML Kit) |
| iOS, macOS | Yes | Scanner plugin (Apple Vision) |
| Web | Yes, where the browser allows camera access | Read in the app (zxing2) |
| Windows, Linux | No: the scanner says the camera is not available and offers **Scan QR from Gallery** | Read in the app (zxing2) |

The scanner plugin has no camera or picture reader on Windows and Linux, and no picture reader on web, so those platforms decode the picture's pixels with the zxing2 package. Large photos are scaled down to 1600 pixels on the longest side first.

The flash button shows only for a camera with a flash, so not on web, on Macs or with most front cameras.

## Contact Sharing Format

Contacts are shared using the `meshcore://` URI scheme:
```
meshcore://<hex-encoded-advertisement-packet>
```
This contains the node's public key and metadata. Paste it into another MeshCore app to import.
