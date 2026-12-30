# Users

Accounts are made with Atlantis. Somebody's first request to Switchboard makes their user here.

## GET /user

Your own profile.

```json
{
  "id": "<account ID>",
  "user": "ann",
  "displayName": "ann",
  "level": 1,
  "employee": false,
  "alter_count": 12,
  "counted_alters": 10,
  "background": {"type": "color", "colors": ["#13121F"], "dim": 0},
  "bio": "We are **twelve**.",
  "fields": [{"id": "...", "name": "Description", "type": -1, "order": 0}]
}
```

`counted_alters` is how many others are told about. `background` and `bio` are only there if they were set, and need 0.4.3. For `fields`, see [Fields](/api/fields).

## `GET /user/{name}`

Somebody else's, by username. Works without a token. `fields` is always empty, and `alter_count` is 0 unless you may know it. `counted_alters`, `background` and `bio` are never there. `E1A00` if there is nobody of that name.

For what somebody shows you of their system, use [`/shared`](/api/friends).

### Levels

`level` is a sum of these:

| | | |
|---|---|---|
| 1 | Member | Everybody |
| 2 | App Store | For the reviewers of the app stores |
| 4 | Tester | For demo and test accounts |
| 8 | Banned | Can't use Switchboard |
| 16 | Moderator | |
| 32 | Supporter | |
| 64 | Admin | |
| 128 | Developer | |

## PUT /bio

Since 0.4.3. `{"bio": "..."}`: Markdown with up to 10,000 characters, or `null` for none.

## PUT /background

Since 0.4.3. `{"background": {...}}`: what is behind the app, or `null` for the usual one. See [Data formats](/api/formats).

## DELETE /wipe

> [!CAUTION]
> Erases everything that the account has in Switchboard, except the account itself. It can't be undone. Images are on the CDN, and have to be [deleted there](/api/images).
