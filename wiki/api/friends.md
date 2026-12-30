# Friends

Since 0.4.2.

## GET /friends

```json
{
  "friends":  [{"id": "...", "name": "gil", "employee": false, "since": 1760000000,
                "groups": ["..."], "tell_front": true, "hear_front": false}],
  "incoming": [{"id": "...", "name": "hug", "employee": false, "sent": 1760000000}],
  "outgoing": [],
  "imported": [{"id": "...", "name": "ida", "groups": ["..."]}]
}
```

| | |
|---|---|
| `groups` | Their [permission groups](/api/groups). The first counts most |
| `tell_front` | Whether they may be told when your front changes. Since 0.4.3 |
| `hear_front` | Whether you want to hear of theirs. Since 0.4.3 |
| `employee` | Whether they work for Astara Studios |
| `imported` | Friends from an import, who weren't asked again yet |

## Changing them

| | |
|---|---|
| `POST /friends` | `{name}`, or `{id}`. Asks somebody, or accepts if they asked before. `data` is `{"state": "sent"}` or `{"state": "friends"}` |
| `PATCH /friends/{id}` | `{groups?, tell_front?, hear_front?}`. `groups` are exactly these, in this order. What isn't given stays |
| `DELETE /friends/{id}` | `{from}`: see below |

| `from` | |
|---|---|
| `friends` | Ends it, for both |
| `incoming` | Declines a request |
| `outgoing` | Takes a request back |
| `imported` | Forgets them |

Whoever sent a request isn't told that it was declined. For them, it goes on waiting.

## GET /shared

What somebody shows you of their system: `?id={account ID}` or `?user={name}`, and `&skip&count` with 100 unless told otherwise, and at most 500.

```json
{
  "id": "...", "name": "gil", "employee": false,
  "count": 7,
  "background": null,
  "bio": "We are **seven**.",
  "fields": [{"id": "...", "name": "Role", "type": 0, "order": 3}],
  "alters": [{
    "id": "...", "user": "...", "name": "One", "avatar_url": "https://...", "banner_url": "",
    "background": null, "front": 1760000000,
    "fields": [{"id": "...", "value": {"type": 0, "data": "host"}}]
  }],
  "next": 100
}
```

- `next` is what to use as `skip` for more, or `null` at the end.
- `front` is since when they are fronting. It is `null` if they aren't, **or if you may not know**.
- `name` is `null` where it is hidden. `count` is `null` if you may not know it.
- An alter that you may not see isn't in the list at all.
- Images have their full address here, and `fields` isn't base64.

With your own ID and `&groups={id},{id}`, it is what somebody with these groups would see.
