# Alters

## GET /alters

`?skip={n}&count={n}`: one page, with at most 500. Without `count`, all of them.

```json
{"count": 50, "total": 120, "done": false, "alters": [ ... ]}
```

> [!IMPORTANT]
> A page can have fewer alters than you asked for and not be the last. Go on, with `skip` raised by `count` of the reply, until `done` is `true`.

`GET /alters/{user ID}` lists those of somebody else. Admin only.

### An alter

```json
{
  "id": "...",
  "user": "<account ID>",
  "name": "Juniper",
  "avatar_url": "https://...",
  "banner_url": "",
  "background": null,
  "order": 0,
  "subid": 0,
  "parent": "00000000-0000-0000-0000-000000000000",
  "flags": 0,
  "fields": "eyJBIjogW119",
  "proxy_name": "",
  "proxies": ["J: text"]
}
```

| | |
|---|---|
| `avatar_url`, `banner_url` | Empty, an `https` address, or the name of an image. See [Images](/api/images) |
| `background` | Behind their page, or `null`. Since 0.4.3. See [Data formats](/api/formats) |
| `flags` | `2` leaves them out of the number of alters that others see |
| `fields` | What is filled in, as base64. See [Data formats](/api/formats) |
| `parent` | Another alter, or none, which is `null` or only zeros |
| `proxies` | `text` stands for the message. Without it, the tag is a prefix |

## PUT /alters/order

`{"ids": ["...", "..."]}`: these come first, in this order. All others follow as they were.

## PUT /alter/new

```json
{"alter": {"name": "Juniper"}}
```

Only `name` is needed. The others are `avatar`, `banner`, `background`, `fields`, `subid`, `parent`, `proxy_name` and `proxies`. `data` in the reply is the new alter with its `id`.

> [!NOTE]
> When writing, it is `avatar` and `banner`. When reading, it is `avatar_url` and `banner_url`.

## `GET /alter/{id}`

One alter. That of somebody else: admin only.

## `PATCH /alter/{id}`

`{"alter": {...}}` with any of the above, and `flags`. What isn't given stays. `fields` replaces all fields at once, so send the ones that you didn't change, too.

## `DELETE /alter/{id}`

Also deletes when they fronted, and takes them out of folders.
