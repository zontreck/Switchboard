# Fronting

One front is one time that one alter fronted:

```json
{"id": "...", "alter": "...", "start": 1760000000, "end": 0}
```

An `end` of 0 means that they are still in front.

| | |
|---|---|
| `GET /fronting` | Who is in front, the newest first |
| `GET /fronting?history=true` | Every front there was, the newest first |
| `POST /fronting` | `{alter}`: puts an alter in front, from now on. The reason is `already fronting` if they are |
| `PATCH /fronting` | `{id}`, where `id` is that of the **alter**: takes them out of front |
| `PUT /fronting` | `{alter, start, end}`: adds a time to the history |
| `PATCH /fronting` | `{front, start, end?}`, where `front` is the ID of the **front**: corrects when it was. Since 0.4.3 |
| `DELETE /fronting` | `{id}`, that of the front: removes it from the history |

> [!NOTE]
> If there is nothing, `data` of the two `GET` requests is `null`, not an empty list.

- When correcting, `end` can only be given if the front is over.
- No end can be before its start. Corrections can't be in the future.
- `GET` takes `&user={account ID}` for somebody else's. Admin only.

Every change also counts as a change of front for the Discord bot, and for [friends who want to know](/api/notifications).
