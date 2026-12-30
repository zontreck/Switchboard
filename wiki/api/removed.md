# Removed endpoints

These are gone since the server became `switchboardd` 0.1.0 and accounts moved to Atlantis. Older documentation and programs may still mention them.

| | Instead |
|---|---|
| `/auth/login`, `/auth/refresh`, `/auth/logout` | The same paths of Atlantis: see [Signing in](/api/auth) |
| `/auth/password` | The account page of Atlantis |
| `/auth/tokens` | [Personal access tokens](/api/auth) |
| `PUT /user` | Accounts are made with Atlantis |
| `/sync/key` | Nothing. Switchboard makes no tokens of its own, so it has no keys |
| `/images`, `/avatar` | [The CDN](/api/images) |
| `/folders` | [`/organize` and `/folder`](/api/folders) |
| `/cron` | Nothing. The server cleans up by itself |

The error codes `E0A0A`, `E1A02`, `E2A00` and `E2A01` belonged to these, and aren't used any more.
