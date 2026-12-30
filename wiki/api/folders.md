# Folders

An alter can be in any number of folders, and folders can be in each other.

## GET /organize

```json
{
  "folders": [{
    "id": "...", "parent": null, "name": "Family", "color": "FF336699", "desc": "",
    "order": 0, "counted": null, "alters": ["..."]
  }],
  "tags": []
}
```

> [!NOTE]
> Before 0.4.3 there were also tags, in `tags`, with paths that start with `/tag`. They are folders now. `tags` is always empty, and `/tag` does the same as `/folder`.

## Changing them

| | |
|---|---|
| `POST /folder/new` | `{name, color?, desc?, parent?, counted?}`. `data` is `{id}` |
| `PATCH /folder/{id}` | Any of the same, and `order`. `"parent": null` moves it to the top |
| `PUT /folder/{id}` | `{"alters": ["..."]}`: exactly these are in it, in this order |
| `DELETE /folder/{id}` | The folders in it go too. Alters are never deleted |

`color` is 8 hexadecimal digits, `AARRGGBB`, or empty.

## counted

Whether the alters in it are in the number of alters that others see.

| | |
|---|---|
| `false` | They aren't |
| `true` | They are, even if the folder above says otherwise |
| `null` | As in the folder above |

If somebody is in a folder and in one below it, only the lower one matters. If any of their folders leaves them out, they are left out. A single alter is left out with the flag `2`.
