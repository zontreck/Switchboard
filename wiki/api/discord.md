# Discord

What the bot uses. Discord IDs are strings.

## Linking

Both sides are needed, so that nobody links an account that isn't theirs:

1. The bot asks for a code with `POST /discord/link`, and shows it.
2. The person enters it in the app, which sends it to `POST /discord/confirm` and shows the confirmation.
3. They give that to the bot, which sends it to `PUT /discord/link`.

| | |
|---|---|
| `POST /discord/link` (admin) | `{discord_id, discord_name}`. `data` is `{code, expires}`. Good for 10 minutes |
| `POST /discord/confirm` | `{code}`, from the app. `data` is `{confirmation, discord_name}` |
| `PUT /discord/link` (admin) | `{discord_id, confirmation}`. `data` is `{user, username}`. Five wrong ones end it |

A wrong or old code is `E4A00`.

## Links and settings

| | |
|---|---|
| `GET /discord` | Own links: `[{discord_id, discord_name, linked_at, proxy_mode}]` |
| `PATCH /discord` | `{discord_id, proxy_mode}`. Own, or admin |
| `DELETE /discord` | `{discord_id}`. Own, or admin |
| `GET /discord/settings` | `{tag, tag_on, show_pronouns}`, for all links of the account. Since 0.4.2 |
| `PATCH /discord/settings` | Any of the same. With `discord_id`, those of whoever that is linked to: own, or admin |

| `proxy_mode` | Which messages are proxied |
|---|---|
| `off` | None |
| `tags` | Those with proxy tags |
| `front` | Those, and all others as whoever came to the front last |
| `sticky` | Those, and all others as whoever was proxied last |

## For the bot

All of these are for admins.

| | |
|---|---|
| `GET /discord/users/{discord ID}` | `{user, username, proxy_mode, last, tag, show_pronouns, fronting: [card]}`. `last` is the ID of whoever was proxied last, or `null`. `E3A00` if not linked |
| `GET /discord/alters/{discord ID}` | All alters, as cards without `bio` |
| `GET /discord/fronting?since={time}` | `{now, changed: [discord ID]}`: whose front changed. Use `now` as `since` the next time |
| `POST /discord/messages` | `{message_id, channel_id, guild_id?, discord_id, alter}`, after proxying |
| `GET /discord/messages/{message ID}` | `{discord_id, channel_id, alter: card}`. Kept for 90 days |
| `DELETE /discord/messages/{message ID}` | |

A card is:

```json
{
  "id": "...", "name": "Ann", "proxy_name": "", "proxies": ["A:text"], "pronouns": "she/her",
  "color": "FF336699", "avatar": "https://...", "banner": null, "bio": "...", "start": 1760000000
}
```

`avatar`, `banner`, `color` and `start` can be `null`.
