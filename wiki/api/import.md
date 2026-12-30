# Import

## POST /import

Puts a whole system into the account, or nothing if anything about it is wrong.

```json
{"mode": "merge", "data": { ... }}
```

`data` is an export of the app in JSON: see [Data formats](/api/formats). Images in it are ignored, as the app uploads those.

| `mode` | |
|---|---|
| `merge` | Adds what isn't there. What came from the same file before is found again, and stays as it is now |
| `replace` | First deletes all alters, front history, custom fields, folders and permission groups. Discord links stay |

The reply says how many were added:

```json
{"fields": 3, "alters": 12, "fronting": 240, "folders": 4, "friends": 2}
```

## Good to know

- With `replace`, the Discord settings of the file replace one's own. With `merge`, they only fill in what was never set.
- With `merge`, permission groups that are there stay as they are, but new alters are hidden and shown in them as in the file.
- Nobody becomes a friend by an import. Those in the file go to `imported` in [`GET /friends`](/api/friends).
- This is the only request that can have 32 MiB. Any proxy in front of the server has to allow that.
