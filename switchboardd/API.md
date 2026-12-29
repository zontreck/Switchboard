# Switchboard API (switchboardd)

Accounts belong to Atlantis. This server keeps no passwords and issues no tokens. Send `Authorization: Bearer <token>` with one of:

- an Atlantis **access token**, from `POST /auth/login` on Atlantis. Lasts 15 minutes; the app renews it with Atlantis.
- an Atlantis **personal access token** (`atp_...`) for the product `switchboard`, with `read`, `write` or `admin` access.

Replies have the envelope `{"success", "reason", "path", "type", "id", "data"}`. Errors have `success: false` and a code in `reason` (see `lib/errors.dart`); the status is 200 unless noted. `503` with `E2A03` means Atlantis could not be asked: the token may be fine, so don't sign out.

A `read` token may only make `GET` requests (`E1A04` otherwise). **Admin** below means a personal token with `admin` access, or a signed-in administrator.

## Data

| | |
|---|---|
| `GET /version`, `/sync/policy` | No token needed. The policies are Markdown: `{enabled, tos, privacy}` |
| `GET /auth/check` | `data`: `{user, username, access, admin}` |
| `GET /user`, `/user/{name}` | Own profile, or a public one |
| `DELETE /wipe` | Deletes everything of the account except the account |
| `POST /import` | `{mode, data}`, see below |
| `GET /alters[/{user}]?skip&count` | Another `{user}`: admin. A page can have fewer than `count` and not be the last: go on until `done` |
| `PUT /alters/order` | `{ids: [...]}`: every listed alter in its new order |
| `GET, PATCH, DELETE /alter/{id}`, `PUT /alter/new` | `{alter: {...}}`. `GET` of somebody else's: admin |
| `GET /fields`, `GET, POST, DELETE /field/{id}` | |
| `GET, POST, PUT, DELETE, PATCH /fronting` | `GET ?user={id}`: admin |

## Import

`POST /import` puts a whole system into the account, or nothing if anything about it is wrong. `data` is an export of the app in JSON, as described in `lib/dart/codecs/switchboard_format.dart` of the app; images in it are ignored, as the app uploads those. `mode` is:

- `merge`: adds what isn't there. Whatever came from the same file before is found again, and stays as it is now.
- `replace`: first deletes all alters, front history, custom fields, folders and tags. Discord links stay.

`data` in the reply says how many were added: `{fields, alters, fronting, folders, tags}`. This is the only request that can have 32 MiB; all others can have 2 MiB. A proxy in front of the server has to allow that.

## Folders and tags

An alter can be in any number of folders and have any number of tags. Folders nest; tags don't.

| | |
|---|---|
| `GET /organize` | `{folders: [{id, parent, name, color, desc, order, alters: [id]}], tags: [{id, name, color, order, alters: [id]}]}` |
| `POST /folder/new`, `/tag/new` | `{name, color?, desc?, parent?}` (`desc`, `parent`: folders). `data`: `{id}` |
| `PATCH /folder/{id}`, `/tag/{id}` | Any of the same, and `order`. `parent: null` moves a folder to the top |
| `DELETE /folder/{id}`, `/tag/{id}` | A folder's subfolders go too. Alters are never deleted |
| `PUT /folder/{id}`, `/tag/{id}` | `{alters: [id]}`: exactly these are in it, in this order |

Colors are 8 hexadecimal digits, `AARRGGBB`.

## Images

Images are not here: they are on the Atlantis sub-CDN, in the collections `avatars` and `images` of the product `switchboard`. The app uploads there directly. An alter's `avatar_url` and `banner_url` are either empty, an `https` address, or the name of one of the owner's images. That one is at `<CDN>/files/images/<user>/<name>`. Those in `avatars` always go by their address.

## Notifications

For what is announced in Atlantis. See README.md for what the server needs to send them.

| | |
|---|---|
| `GET /push` | `data`: `{ios, android, switchboard, system}`: whether iPhones can get any, what Android signs up with (`{project_id, sender_id, app_id, api_key}`, or null), and what the account wants |
| `PUT /push` | `{switchboard, system}`, both booleans |
| `POST /push/devices` | `{platform, token, sandbox?}`, `platform` being `ios` or `android`. At every start of the app. Not with personal tokens |
| `DELETE /push/devices` | `{token}`, before signing out |

## Discord

Linking takes both sides, so that nobody links an account that isn't theirs: the bot shows a code, the person enters it in the app, and the app shows a confirmation that they give the bot.

| | |
|---|---|
| `POST /discord/link` (admin) | `{discord_id, discord_name}`, the name up to 64 characters. `data`: `{code, expires}`. Good for 10 minutes |
| `POST /discord/confirm` | `{code}`, from the app. `data`: `{confirmation, discord_name}`. `E4A00` if the code is wrong or too old |
| `PUT /discord/link` (admin) | `{discord_id, confirmation}`. `data`: `{user, username}`. `E4A00` if the confirmation is wrong, and five wrong ones end it |
| `GET /discord` | Own links: `[{discord_id, discord_name, linked_at, proxy_mode}]` |
| `PATCH /discord` | `{discord_id, proxy_mode}`. Own, or admin |
| `DELETE /discord` | `{discord_id}`. Own, or admin |
| `GET /discord/users/{discord_id}` (admin) | `{user, username, proxy_mode, last, fronting: [card]}`, newest front first. `last` is the ID of the alter who was proxied last, or null; they may be deleted since. `E3A00` if not linked |
| `GET /discord/alters/{discord_id}` (admin) | `[card]`, all of them, without `bio` |
| `GET /discord/fronting?since={unix}` (admin) | `{now, changed: [discord_id]}`: whose front changed since. Ask with the last `now` |
| `POST /discord/messages` (admin) | `{message_id, channel_id, guild_id?, discord_id, alter}` after proxying |
| `GET /discord/messages/{message_id}` (admin) | `{discord_id, channel_id, alter: card}`. Kept for 90 days |
| `DELETE /discord/messages/{message_id}` (admin) | |

`proxy_mode` is `off`, `tags` (only messages with an alter's proxy tags), `front` (those, and otherwise as the alter who has been fronting shortest), or `sticky` (those, and otherwise as `last`, or like `front` while there is none).

Discord IDs are strings. A `card` is

```json
{"id": "...", "name": "Ann", "proxy_name": "", "proxies": ["A:text"], "pronouns": "she/her",
 "color": "FF336699", "avatar": "https://...", "banner": null, "bio": "...", "start": 1760000000}
```

`avatar`, `banner`, `color` and `start` can be null. A proxy tag has the word `text` where the message goes; without it, it is a prefix.
