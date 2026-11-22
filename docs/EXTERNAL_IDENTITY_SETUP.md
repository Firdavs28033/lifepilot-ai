# External Identity Setup (Google, Apple, Telegram)

**Telegram** (Prompt 006.2) uses a different, browser-based OIDC code flow with PKCE and has
its own guide: [TELEGRAM_AUTH_SETUP.md](TELEGRAM_AUTH_SETUP.md). It is configuration-blocked
and not verified with real Telegram either. Linking (Telegram) and unlinking (any provider)
are now available: `POST /auth/identities/telegram/link`, `DELETE /auth/identities/{provider}`.


**Status: configuration-blocked.** The backend verification code exists and is tested with
locally generated RSA keys, but **no real Google or Apple sign-in has been performed or
verified**. Until the steps below are done, `POST /api/v1/auth/oauth/{google|apple}` returns
`503 provider_not_configured` and the app shows both buttons as "Not available yet".
Nothing is simulated.

## How it works

1. The mobile app obtains an **ID token** from the platform SDK (Google Sign-In / Sign in with
   Apple) with a random `nonce` it generated (Apple: the SHA-256 of the nonce is sent to Apple).
2. The app sends `{id_token, nonce}` to the backend over HTTPS (never in a URL).
3. The backend verifies: RS256 signature against the provider's JWKS
   (`https://www.googleapis.com/oauth2/v3/certs`, `https://appleid.apple.com/auth/keys`),
   `iss`, `aud` ∈ configured client IDs, `exp`/`iat`, `sub`, and the nonce.
4. Identity = (`provider`, `sub`). A new identity with a **verified** email creates a
   passwordless account. If an account with that email already exists, the backend returns
   `409 account_link_required`: it never links automatically by email (takeover risk).
   Linking with the existing password is planned (Phase 05+).

## Backend configuration

| Variable | Value |
|----------|-------|
| `GOOGLE_CLIENT_IDS` | Comma-separated OAuth client IDs whose tokens are accepted (Android, iOS and/or web client IDs from the Google Cloud console) |
| `APPLE_CLIENT_IDS` | Comma-separated Apple identifiers (the iOS bundle ID; a Services ID for web/Android flows) |

The backend needs outbound HTTPS to the JWKS endpoints (keys are cached by `PyJWKClient`).
No client secrets are needed for ID-token verification.

## Google (to do by the project owner)

1. Google Cloud console → create OAuth consent screen (app name, support email, privacy
   policy URL; scopes `openid email profile`).
2. Create OAuth client IDs: **Android** (package name + SHA-1 of the signing certificate for
   each build type) and **iOS** (bundle ID); optionally a **Web** client ID used as
   `serverClientId` so the ID token's `aud` is the web client.
3. Put the accepted client ID(s) in `GOOGLE_CLIENT_IDS`.
4. Mobile (future work): add the Google Sign-In plugin, request an ID token with a nonce, call
   the backend. The application ID and signing configuration must not change.

## Apple (to do by the project owner)

1. Apple Developer account → enable *Sign in with Apple* for the App ID.
2. For Android/web flows create a Services ID and return URL (requires a verified domain).
3. Put the bundle ID (and Services ID if used) in `APPLE_CLIENT_IDS`.
4. Note: Apple shares the email only on the first authorization and may use a private relay
   address; the backend requires a verified email for new accounts.

## Verification checklist (before reporting it as working)

- [ ] Real Google ID token from a debug build accepted; account created; second sign-in maps
      to the same user.
- [ ] Token for another client ID rejected (`401 invalid_external_token`).
- [ ] Replayed token with a different nonce rejected.
- [ ] Existing password account with the same email → `409 account_link_required`.
- [ ] Same checks for Apple on a real device.
