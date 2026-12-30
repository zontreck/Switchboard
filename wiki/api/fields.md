# Fields

These are the definitions. What an alter has in them is in `fields` of the [alter](/api/alters), as described under [Data formats](/api/formats).

## GET /fields

All, in order.

```json
[{"id": "...", "name": "Description", "type": -1, "order": 0}]
```

| Type | |
|---|---|
| -1 | Description. Built in |
| -2 | Color. Built in |
| -3 | Pronouns. Built in |
| 0 | Short text |
| 1 | Long text, with Markdown |
| 2 | Color |
| 3 | Date |
| 4 | Number |
| 5 | Yes or no |
| 6 | List of colors. In the app since 0.4.3 |
| 7 | Progress bar. In the app since 0.4.3 |
| 8 | Seal of Astara. In the app since 0.4.4. Only employees of Astara Studios can make it, and there is one at most. Its name and type can't be changed |

Treat types that you don't know as unknown, and keep what is in them.

## Single fields

| | |
|---|---|
| `GET /field/{id}` | One field |
| `POST /field/new` | `{name, type, order?}`. Built-in types can't be made |
| `POST /field/{id}` | `{name, type, order?}`. All of them again: without `order`, it becomes 0. The type of a built-in field stays |
| `DELETE /field/{id}` | Not for built-in ones |

Changing the type doesn't change what the alters have in it.
