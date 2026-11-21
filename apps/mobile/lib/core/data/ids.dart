import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

final _random = Random.secure();

/// RFC 4122 version 4 UUID (random), e.g. `3f2b8c1e-9d4a-4c7e-8b2f-1a6d5e9c0b74`.
///
/// Used as the primary key of every locally stored record so that ids stay
/// globally unique when the local database is synchronised with a server later.
String newUuid() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// RFC 4122 version 5 (SHA-1, name-based) UUID: the same input gives the same id on
/// every device and on the server (Python `uuid.uuid5`).
String uuid5(String namespace, String name) {
  final nsHex = namespace.replaceAll('-', '');
  final ns = [for (var i = 0; i < 32; i += 2) int.parse(nsHex.substring(i, i + 2), radix: 16)];
  final bytes = sha1.convert([...ns, ...utf8.encode(name)]).bytes.sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50; // version 5
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Shared with the backend (docs/SYNC_PROTOCOL.md §4).
const habitRecordNamespace = '6f1c2c1e-6a35-4d8a-9a1f-6f0d7f3b9a10';

/// One habit record per habit and local day, with the same id on every device.
String habitRecordId(String habitId, String recordDate) =>
    uuid5(habitRecordNamespace, '$habitId:$recordDate');
