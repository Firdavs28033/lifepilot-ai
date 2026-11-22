import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Minimal identity shown while offline. Display-only: the server stays the authority.
@immutable
class CachedIdentity {
  const CachedIdentity({
    required this.userId,
    required this.email,
    required this.emailVerified,
    this.displayName,
  });

  final String userId;

  /// Null for accounts created with Telegram (no email shared).
  final String? email;
  final bool emailVerified;
  final String? displayName;

  Map<String, Object?> toJson() => {
    'id': userId,
    'email': email,
    'email_verified': emailVerified,
    'display_name': displayName,
  };

  static CachedIdentity? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'], email = json['email'];
    if (id is! String || (email != null && email is! String)) return null;
    return CachedIdentity(
      userId: id,
      email: email as String?,
      emailVerified: json['email_verified'] == true,
      displayName: json['display_name'] is String ? json['display_name'] as String : null,
    );
  }
}

/// What survives an app restart: the refresh token and a minimal identity.
/// The access token is never persisted (memory only).
@immutable
class StoredSession {
  const StoredSession({required this.refreshToken, required this.identity});

  final String refreshToken;
  final CachedIdentity identity;

  String encode() => jsonEncode({'refresh_token': refreshToken, 'user': identity.toJson()});

  static StoredSession? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      final token = json['refresh_token'];
      final identity = CachedIdentity.fromJson(json['user']);
      if (token is! String || token.isEmpty || identity == null) return null;
      return StoredSession(refreshToken: token, identity: identity);
    } on FormatException {
      return null;
    }
  }
}

/// Credential storage. Implementations must be OS-protected (Keystore/Keychain);
/// never SharedPreferences, SQLite or plain files.
abstract interface class SessionStore {
  Future<StoredSession?> read();
  Future<void> write(StoredSession session);
  Future<void> clear();
}

/// Android: AES-GCM data encrypted with a Keystore-protected key; the files are
/// excluded from backups (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`).
/// iOS: Keychain, available after first unlock, this device only (not synced).
class SecureSessionStore implements SessionStore {
  SecureSessionStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(),
            iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
          );

  static const _key = 'lifepilot.auth.session';
  final FlutterSecureStorage _storage;

  @override
  Future<StoredSession?> read() async => StoredSession.decode(await _storage.read(key: _key));

  @override
  Future<void> write(StoredSession session) => _storage.write(key: _key, value: session.encode());

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// Test double (no plugin, no disk).
class InMemorySessionStore implements SessionStore {
  InMemorySessionStore([this.session]);

  StoredSession? session;

  @override
  Future<StoredSession?> read() async => session;

  @override
  Future<void> write(StoredSession value) async => session = value;

  @override
  Future<void> clear() async => session = null;
}

final sessionStoreProvider = Provider<SessionStore>((ref) => SecureSessionStore());

/// Session read at startup (before the first frame), so the right local workspace
/// opens immediately. Overridden in `main.dart`.
final restoredSessionProvider = Provider<StoredSession?>((ref) => null);
