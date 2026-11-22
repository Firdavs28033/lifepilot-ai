# Telegram Sign-In Setup (Prompt 006.2)

**Status: implemented; real sign-in verified once on Android through a temporary ngrok
tunnel (2026-11-22, §5a). Off by default** (`TELEGRAM_AUTH_ENABLED=false`): without it,
`GET /api/v1/auth/providers` reports `telegram: false`, the app shows "Continue with Telegram"
as *Not available yet*, and the endpoints answer `503 provider_not_configured`. A production
deployment still needs a permanent public HTTPS callback. Nothing is simulated.

Official documentation: <https://core.telegram.org/bots/telegram-login> ·
discovery: <https://oauth.telegram.org/.well-known/openid-configuration>.

## 1. Flow (OpenID Connect Authorization Code + PKCE S256)

```
App                       Backend (FastAPI)                   Telegram (oauth.telegram.org)
 │ PKCE pair (verifier in memory)
 │ POST /auth/telegram/start {code_challenge}
 │ ─────────────────────────▶ transaction (10 min): state hash, app challenge
 │ ◀───────────────────────── {transaction_id, authorization_url}
 │ system browser (Custom Tabs / ASWebAuthenticationSession) ─────────────▶ /auth
 │                                                     user approves in Telegram
 │                            GET /auth/telegram/callback?code&state ◀────── redirect
 │                            state consumed (single use)
 │                            POST /token (Basic client_id:secret, code, code_verifier*) ─▶
 │                            ◀── id_token (access token discarded)
 │                            verify id_token (JWKS, RS256, iss, aud, exp, iat, sub, nonce)
 │ ◀── 302 lifepilot://auth/telegram?transaction_id&handoff&status=ok  (no tokens)
 │ POST /auth/telegram/complete {transaction_id, handoff_code, code_verifier}
 │ ─────────────────────────▶ handoff single use (2 min) + S256(verifier) == app challenge
 │ ◀───────────────────────── LifePilot access + refresh tokens (response body only)
```

\* The PKCE verifier and nonce sent to Telegram are derived on the backend
(`HMAC(TOKEN_HASH_KEY, transaction id)`) and never stored. The app has its **own** PKCE pair
that binds the handoff to the app that started the attempt: an app that intercepts the
custom-scheme redirect gets a handoff code it cannot use.

Scopes: `openid profile` only. No `phone`, no `telegram:bot_access` (bot messaging), no
`ton:wallet`. Only the verified `sub` (identity) and `name` (initial display name, editable)
are used; `preferred_username` and `picture` are ignored and nothing from the app is trusted.

Redirect results the app understands: `status=ok` (with `handoff`), `cancelled`
(`error=access_denied`), `expired` (unknown/used/expired state), `failed` (token rejected,
code exchange refused, PKCE failure), `unavailable` (Telegram unreachable).

## 2. Endpoints

| Method & path | Auth | Purpose |
|---|---|---|
| `GET /api/v1/auth/providers` | none | `{google, apple, telegram}` booleans (no configuration details) |
| `POST /api/v1/auth/telegram/start` | none | Start sign-in; body `{code_challenge, code_challenge_method: "S256", device_label?}` |
| `GET /api/v1/auth/telegram/callback` | none (Telegram redirect) | Exchange + verify; 302 to the app |
| `POST /api/v1/auth/telegram/complete` | none | `{transaction_id, handoff_code, code_verifier}` → token response |
| `POST /api/v1/auth/identities/telegram/link` | bearer + password or recent sign-in | Start linking to the signed-in account |
| `POST /api/v1/auth/identities/telegram/link/complete` | bearer (same account) | Finish linking → user |
| `DELETE /api/v1/auth/identities/{google\|apple\|telegram}` | bearer + password or recent sign-in | Unlink; `409 last_login_method` if it is the last way in |
| `POST /api/v1/users/me/email` · `POST /api/v1/users/me/email/verify` | bearer | Email-less accounts add an email; it becomes the account email only after the code |

Errors: `auth_transaction_invalid` (400; unknown, expired, replayed, wrong handoff or wrong
verifier — not distinguished), `provider_not_configured` / `provider_unavailable` (503),
`identity_in_use` / `identity_already_linked` / `last_login_method` / `email_in_use` (409).
Rate limits: `oauth_ip` (start, callback, complete); `login_account` per user (link, unlink).

## 3. Backend configuration

| Variable | Value |
|---|---|
| `TELEGRAM_AUTH_ENABLED` | `true` to enable (default `false`) |
| `TELEGRAM_CLIENT_ID` | The bot's Client ID from BotFather (Telegram calls it the bot ID; it is the token `aud`) |
| `TELEGRAM_CLIENT_SECRET` | Client Secret from BotFather — **backend only**, secret store / `.env`, never Git or the app |
| `TELEGRAM_REDIRECT_URI` | Public HTTPS URL of the callback, e.g. `https://api.example.com/api/v1/auth/telegram/callback` (must be `https` in production) |
| `TELEGRAM_OIDC_ISSUER` | `https://oauth.telegram.org` (discovery is read from `{issuer}/.well-known/openid-configuration`) |
| `TELEGRAM_APP_REDIRECT_URI` | Where the browser returns to the app; default `lifepilot://auth/telegram` |

With `TELEGRAM_AUTH_ENABLED=true` the app refuses to start unless the ID, secret and redirect
URI are set (and the redirect is HTTPS in production). Outbound HTTPS to `oauth.telegram.org`
is required (discovery, token, JWKS). Endpoints from discovery must be HTTPS on the issuer host.

## 4. BotFather configuration (to do by the project owner)

1. Create (or choose) the LifePilot bot with **@BotFather**.
2. In BotFather's mini app select the bot → **Login Widget**. Copy the **Client ID** and
   **Client Secret** into the backend secret store (`TELEGRAM_CLIENT_ID`,
   `TELEGRAM_CLIENT_SECRET`).
3. Under **Allowed URLs**, add exactly the value of `TELEGRAM_REDIRECT_URI`. Telegram only
   redirects to pre-registered URLs. Use a public HTTPS host you control; Telegram does not
   document support for `http://` or `localhost` redirects, so local development needs an HTTPS
   tunnel or a staging host.
   In the Login Widget screen first tap **Switch to OpenID Connect Login**: the legacy widget
   only takes a domain and has no Client ID/Secret; with it Telegram answers
   `redirect_uri required`.
4. Under **Login Widget → Advanced**, keep the ID token algorithm at **RS256** (the backend pins
   RS256; EdDSA/ES256K are rejected and also disable the `profile` scope at Telegram).
5. Do not enable or request bot messaging for sign-in. Support: @BotSupport with `#oidc`.

## 5a. Live test (2026-11-22, user-authorized)

Android phone (debug APK, `adb reverse tcp:8000`), local backend exposed through a temporary
ngrok HTTPS tunnel (stopped afterwards; Telegram switched off again in `.env`), the owner's bot
switched to **OpenID Connect Login** in BotFather with the full callback URL registered.

- Worked: discovery; authorization page; code exchange (`/token` 200); ID token accepted
  (RS256, `iss`, `aud`, `exp`, `iat`, `sub`); handoff + app PKCE; new account with **no email
  and no password**, Telegram name as display name; signing out and in again returned to the
  **same** account (one identity, one user); audit events `account_created` /
  `login_succeeded` with `method: telegram`.
- Lessons: the legacy Login Widget domain field does not apply to OIDC — Telegram answers
  `redirect_uri required` until the bot is switched to OpenID Connect and the exact callback
  URL is allowed. ngrok's free tier shows an interstitial page before the callback.
- Not explained: three earlier attempts (before the bot settings were final) got a token from
  Telegram that the backend rejected; the rejection reason was not logged then. The backend
  now logs `telegram_token_rejected` with our fixed reason and the library error type (never
  the token or claims), so a recurrence will show the cause.
- Not tested live: cancellation in Telegram, linking/unlinking with real Telegram, iOS,
  whether Telegram echoes `nonce`.

## 5. Verification checklist (before reporting Telegram sign-in as working)

- [x] Discovery reachable from the backend; `GET /auth/providers` → `telegram: true`.
- [x] Debug APK: "Continue with Telegram" → Telegram page → approve → back in the app,
      signed in; the account has no email and shows the Telegram name.
- [ ] Inspect one real ID token's claims (no logging in production): confirm `aud` equals the
      Client ID, `sub` is stable across sign-ins, whether `nonce` is echoed. Telegram does not
      document `nonce` for this flow, so a missing `nonce` is accepted when state + PKCE pass
      (§7); if Telegram echoes it, consider making it mandatory.
- [x] Second sign-in maps to the same LifePilot account.
- [ ] Cancel in Telegram → app shows "cancelled", stays signed out.
- [ ] Link Telegram to an email account; sign in with Telegram → same account.
- [ ] Unlinking the last method is refused.
- [ ] iOS build and sign-in on a real iPhone (not possible on the Windows host).

## 6. Mobile

- `flutter_web_auth_2` 5.1.0 opens the system browser (Custom Tabs on Android,
  `ASWebAuthenticationSession` with `preferEphemeral` on iOS) and receives
  `lifepilot://auth/telegram`. Android: `CallbackActivity` intent filter in
  `AndroidManifest.xml` (scheme `lifepilot`, host `auth`, path `/telegram`). iOS needs no
  URL-type registration for `ASWebAuthenticationSession`.
- The app never holds the client secret, never sees the Telegram password/OTP, and never uses
  MTProto, Telethon, Pyrogram or userbots.
- Tokens: the LifePilot refresh token goes to `SessionStore` (secure storage), the access token
  stays in memory — exactly as for email sign-in. Telegram tokens never reach the app.
- After sign-in the existing workspace rules apply: own SQLite file per account; the first
  sign-in on a device with guest data asks; guest data is only uploaded through the import
  consent screen.
- Connected accounts (Profile → Account → Connected accounts) shows Email, Telegram, Google,
  Apple as connected / not connected / not available yet; linking asks for confirmation and
  the password (or a recent sign-in), and the last method cannot be disconnected.

**Recommended for production:** a verified HTTPS App Link / Universal Link
(`https://<domain>/app/telegram`, with `assetlinks.json` / `apple-app-site-association`) as
`TELEGRAM_APP_REDIRECT_URI` instead of the custom scheme. The handoff + app PKCE design keeps
the custom scheme safe against interception, but App Links also prevent another app from
receiving the redirect at all. This requires a domain (not available yet).

## 7. Known limitations

- Real Telegram sign-in verified once on Android through a temporary tunnel only; no
  permanent public HTTPS callback yet.
- `nonce` is optional because Telegram documents it only for its JS library.
- The brand mark is a simplified drawing in code (`TelegramMark`); replace it with the official
  asset from Telegram's brand resources once downloaded with approval.
- Google/Apple linking from the app is still not available (no SDKs); unlink works for any
  provider through the API.
- iOS not built or tested (Windows host).
- Local workspaces are **not encrypted** yet (SQLCipher remains a release blocker from Phase 05);
  this task did not change that.

## 8. Future Telegram assistant (not implemented)

Possible later features: daily reminders, morning briefing, evening AI reviews, weekly
reports, quick task creation, voice journal submissions, AI Coach conversations, a Telegram
Mini App. Rules for that work:

- Messaging needs a **separate, informed consent** (`telegram:bot_access` requested only in
  that flow, revocable in the app), never during ordinary sign-in.
- Bot traffic goes through the backend only; the bot token is a backend secret.
- AI features keep the Phase 06 rules (consent per category, no guest data, proposals need
  confirmation in the app).
- Message content is personal data: documented retention, export and deletion before launch.
