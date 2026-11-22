import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

/// The user closed the browser or went back before finishing.
class BrowserAuthCancelled implements Exception {
  const BrowserAuthCancelled();
}

/// Opens a provider's sign-in page in the system browser (Custom Tabs on Android,
/// ASWebAuthenticationSession on iOS) and returns the URL the backend redirected back to.
///
/// The system browser is used on purpose: the app never sees what the user types at the
/// provider (docs/TELEGRAM_AUTH_SETUP.md).
abstract interface class BrowserAuth {
  Future<Uri> authenticate(Uri url, {required String callbackScheme});
}

class SystemBrowserAuth implements BrowserAuth {
  const SystemBrowserAuth();

  @override
  Future<Uri> authenticate(Uri url, {required String callbackScheme}) async {
    try {
      final result = await FlutterWebAuth2.authenticate(
        url: url.toString(),
        callbackUrlScheme: callbackScheme,
        // No cookies shared with the user's browser profile after sign-in.
        options: const FlutterWebAuth2Options(preferEphemeral: true),
      );
      return Uri.parse(result);
    } on PlatformException catch (error) {
      if (error.code == 'CANCELED') throw const BrowserAuthCancelled();
      rethrow;
    }
  }
}

final browserAuthProvider = Provider<BrowserAuth>((ref) => const SystemBrowserAuth());

/// RFC 7636 proof key held only in memory for one sign-in attempt. The backend gets only
/// the S256 [challenge]; the [verifier] proves this app started the attempt.
class PkcePair {
  PkcePair._(this.verifier) : challenge = s256(verifier);

  factory PkcePair.generate([Random? random]) {
    final rng = random ?? Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return PkcePair._(base64Url.encode(bytes).replaceAll('=', ''));
  }

  final String verifier;
  final String challenge;

  static String s256(String verifier) =>
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
}
