import 'dart:math';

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
