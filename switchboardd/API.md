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
| `GET /user`, `/user/{name}` | Own profile, or a public one, with `employee`. For others, `fields` is empty, and `alter_count` is 0 unless they may know it. One's own also has `counted_alters`: how many others are told about, and `background` and `bio`, if there are any |
| `PUT /background` | `{background}`: what is behind the app, see Backgrounds. `null` for the usual one |
| `PUT /bio` | `{bio}`: what somebody writes about their whole system, in Markdown, up to 10000 characters. `null` for nothing |
| `DELETE /wipe` | Deletes everything of the account except the account |
| `POST /import` | `{mode, data}`, see below |
| `GET /alters[/{user}]?skip&count` | Another `{user}`: admin. A page can have fewer than `count` and not be the last: go on until `done` |
| `PUT /alters/order` | `{ids: [...]}`: every listed alter in its new order |
| `GET, PATCH, DELETE /alter/{id}`, `PUT /alter/new` | `{alter: {...}}`. `GET` of somebody else's: admin |
| `GET /fields`, `GET, POST, DELETE /field/{id}` | `{name, type, order}`. Types: 0 short text, 1 Markdown, 2 color, 3 date, 4 number, 5 yes or no, 6 list of colors, 7 progress bar, 8 Seal of Astara. Only employees can make the last one, there is one at most, and its name and type can't be changed. A color is `[alpha, red, green, blue]`, and a list has rows of them, each with a name as a fifth part if it was given one. A progress bar is `[percent, {how it looks}]`, and a seal is `[size, {place, side}]`, or empty for none |
| `GET, POST, PUT, DELETE, PATCH /fronting` | `GET ?user={id}`: admin. `PATCH {id: alter ID}` takes an alter out of front, `PATCH {front, start, end?}` corrects when a front was, with an `end` only if it is over |

## Import

`POST /import` puts a whole system into the account, or nothing if anything about it is wrong. `data` is an export of the app in JSON, as described in `lib/dart/codecs/switchboard_format.dart` of the app; images in it are ignored, as the app uploads those. `mode` is:

- `merge`: adds what isn't there. Whatever came from the same file before is found again, and stays as it is now.
- `replace`: first deletes all alters, front history, custom fields and folders. Discord links stay.

The Discord settings of the file replace one's own with `replace`. With `merge` they only fill in what was never set, and a missing system tag.

`data` in the reply says how many were added: `{fields, alters, fronting, folders, friends}`. This is the only request that can have 32 MiB; all others can have 2 MiB. A proxy in front of the server has to allow that.

Permission groups are replaced along with everything else, and a friend who had one that is gone has none after that. When only adding, groups that are there stay as they are, but new alters are hidden and shown in them just as in the file. Nobody becomes a friend by an import: those in the file go to `imported`.

## Folders

An alter can be in any number of folders, and folders can be in each other. There were also tags, which couldn't. They are folders now, `/tag` is the same as `/folder`, and `tags` in an import become folders at the top.

| | |
|---|---|
| `GET /organize` | `{folders: [{id, parent, name, color, desc, order, counted, alters: [id]}], tags: []}` |
| `POST /folder/new` | `{name, color?, desc?, parent?, counted?}`. `data`: `{id}` |
| `PATCH /folder/{id}` | Any of the same, and `order`. `parent: null` moves a folder to the top |
| `DELETE /folder/{id}` | A folder's subfolders go too. Alters are never deleted |
| `PUT /folder/{id}` | `{alters: [id]}`: exactly these are in it, in this order |

Colors are 8 hexadecimal digits, `AARRGGBB`.

`counted` says whether the alters in it are in the number that others see: `false` leaves them out. For a folder, it is also for those below it, up to one that says otherwise; `true` counts them again, and `null` is as in the folder above. For whoever is in a folder and in one below it, only the lower one matters. A tag can only have `false` or `null`. An alter is left out by itself with the flag 2.

## Friends

| | |
|---|---|
| `GET /friends` | `{friends: [{id, name, employee, since, groups, tell_front, hear_front}], incoming: [{id, name, employee, sent}], outgoing, imported: [{id, name, groups}]}`. `groups` are IDs, the first counts most. `tell_front`: whether they hear of one's own front changes, `hear_front`: whether one wants to hear of theirs. `employee`: whether they work for Astara Studios, as Atlantis said when they last used Switchboard |
| `POST /friends` | `{name}`, or `{id}`. Asks somebody, or accepts if they asked before. `data`: `{state}`, which is `sent` or `friends` |
| `PATCH /friends/{id}` | `{groups?: [id], tell_front?, hear_front?}`: exactly these groups, in this order. What isn't given stays |
| `DELETE /friends/{id}` | `{from}`: `friends` (for both), `incoming` (declines), `outgoing` (takes it back), or `imported` |
| `GET /groups` | `[{id, kind, name, all, alters}]`. `kind`: `friends`, `everyone` or `custom` |
| `POST /groups` | `{name, copy?}`, where `copy` is the ID of another. `data`: `{id}` |
| `PATCH /groups/{id}` | `{name?, all?, alters?}`. Only changes what is in it, and `null` takes a rule away. `data`: the group |
| `DELETE /groups/{id}` | Only `custom` ones |
| `GET /shared?id={id}`, `?user={name}` | `&skip&count`: the system of somebody, as far as they show it. `data`: `{id, name, employee, count, background, bio, fields, alters, next}`. With one's own ID and `&groups={id},{id}`, what somebody with these groups would see |

`all` has rules for all alters, `{permission: allowed}`, and `alters` for single ones, `{alter ID: {permission: allowed}}`. The permissions are `visible`, `name`, `avatar`, `banner`, `background`, `front`, `description`, `color`, `pronouns`, the ID of any other field, and, only in `all`, `count`, `app_background` and `bio`.

The groups of a friend are asked in order, and Everyone last. The first that has a rule decides, where one for a single alter comes before that for all. Without any, it is hidden. Whoever isn't a friend only has Everyone.

`/shared` doesn't say what it leaves out, except that `name` is `null` where it is hidden. An alter without `visible` isn't in it at all, and one that was hidden by itself isn't in `count` either. Whoever sent a request isn't told that it was declined.

## Images

Images are not here: they are on the Atlantis sub-CDN, in the collections `avatars` and `images` of the product `switchboard`. The app uploads there directly. An alter's `avatar_url` and `banner_url` are either empty, an `https` address, or the name of one of the owner's images. That one is at `<CDN>/files/images/<user>/<name>`. Those in `avatars` always go by their address.

## Backgrounds

The account has one that is behind the whole app, and each alter can have another in `background`, for their page. It is `null`, or one of:

```json
{"type": "color", "colors": ["#13121F"], "dim": 0}
{"type": "gradient", "colors": ["#2B1B5A", "#0B3A4A"], "shape": "linear", "angle": 135, "dim": 0}
{"type": "image", "image": "...", "fit": "cover", "dim": 40}
```

`dim` is how much black is over it, from 0 to 90 percent. A gradient has 2 to 6 colors, and its `shape` is `linear`, `radial`, `sweep` or `glow`; `angle` is from 0 to 359. An `image` is like a `banner_url`, and can be a GIF. `fit` is `cover`, `contain` or `tile`. Anything else is refused.

## Notifications

For friend requests, front changes of friends, and what is announced in Atlantis. See README.md for what the server needs to send them.

A front change is sent about a minute after the last one, if both have `fronts` or `share_fronts` and `hear_front` or `tell_front` on, and only has what the permission groups show.

| | |
|---|---|
| `GET /push` | `data`: `{ios, android, updates, alerts, requests, fronts, share_fronts}`: whether iPhones can get any, what Android signs up with (`{project_id, sender_id, app_id, api_key}`, or null), and what the account wants. `updates` are the notices of that kind in Atlantis, and `alerts` all others. `share_fronts`: whether friends hear of one's own front. It is off at first. Apps before 0.4.3 know `updates` as `switchboard`, and `alerts` as `system` |
| `PUT /push` | Any of these five, as booleans. What isn't given stays |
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
| `GET /discord/settings` | `data`: `{tag, tag_on, show_pronouns}`, for all links of the account |
| `PATCH /discord/settings` | Any of the same, and `data` is what they are then. `tag` has up to 60 characters. With `discord_id`, those of whoever that is linked to: own, or admin |
| `GET /discord/users/{discord_id}` (admin) | `{user, username, proxy_mode, last, tag, show_pronouns, fronting: [card]}`, newest front first. `tag` is empty if it is turned off. `last` is the ID of the alter who was proxied last, or null; they may be deleted since. `E3A00` if not linked |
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
