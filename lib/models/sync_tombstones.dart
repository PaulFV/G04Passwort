import 'dart:convert';

/// Deletions that still have to reach the other devices (cloud sync).
///
/// Maps the id of a deleted item / folder to the deletion time in
/// milliseconds since epoch. Ids are random UUIDs and carry no content.
class SyncTombstones {
  SyncTombstones({Map<String, int>? items, Map<String, int>? folders})
    : items = items ?? {},
      folders = folders ?? {};

  factory SyncTombstones.decode(String? raw) {
    if (raw == null || raw.isEmpty) return SyncTombstones();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      Map<String, int> map(Object? v) => {
        for (final e in (v as Map<String, dynamic>? ?? const {}).entries)
          e.key: (e.value as num).toInt(),
      };
      return SyncTombstones(items: map(j['items']), folders: map(j['folders']));
    } on Object {
      return SyncTombstones();
    }
  }

  final Map<String, int> items;
  final Map<String, int> folders;

  String encode() => jsonEncode({'items': items, 'folders': folders});
}
