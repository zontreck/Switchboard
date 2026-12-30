# Data formats

## What an alter has in their fields

`fields` of an [alter](/api/alters) is base64 of this JSON:

```json
{"A": [
  {"id": "<field ID>", "value": {"type": 0, "data": "host"}}
]}
```

A field that isn't filled in can be missing. This is what `value` has:

| Field | `type` | `data` |
|---|---|---|
| Short text, pronouns | 0 | Text |
| Long text, description | 0 | Text with Markdown |
| Color | 1 | `[alpha, red, green, blue]`, each from 0 to 255 |
| Date | 2 | Unix time in seconds |
| Number | 3 | A whole number |
| Yes or no | 4 | `true` or `false` |
| List of colors | 5 | Rows of colors: `[[[255, 91, 206, 250, "Sky"], [255, 255, 255, 255]]]`. A fifth part is the name of a color. With `"names": true` next to `data`, the names are listed |
| Progress bar | 6 | `[percent, {how it looks}]` |
| Seal of Astara | 7 | `[size, {"place": ..., "side": ...}]`, or `[]` for none |

> [!IMPORTANT]
> This `type` says how the value is stored. It is **not** the number that the [field](/api/fields) has as its type.

A progress bar looks like this:

```json
[60, {"style": "bar", "motion": "fill", "size": "medium", "color": [255, 124, 77, 255], "round": true, "number": true}]
```

| | |
|---|---|
| `style` | `bar`, `blocks`, `dots`, `liquid` or `ring` |
| `motion` | `none`, `fill`, `shine`, `pulse`, `stripes` |
| `size` | `small`, `medium`, `large` |
| `color`, `second` | `second` is what the color turns into, and can be missing |
| `round`, `number` | Round ends, and whether the number is shown |

A seal has the size `small`, `medium`, `large` or `huge`. Its `place` on the page of the alter is `top`, `name`, `fields` or `bottom`, and its `side` is `left`, `middle` or `right`.

## Backgrounds

Since 0.4.3. One of:

```json
{"type": "color", "colors": ["#13121F"], "dim": 0}
{"type": "gradient", "colors": ["#2B1B5A", "#0B3A4A"], "shape": "linear", "angle": 135, "dim": 0}
{"type": "image", "image": "https://...", "fit": "cover", "dim": 40}
```

| | |
|---|---|
| `dim` | How much black is over it, from 0 to 90 percent |
| `colors` | A gradient has 2 to 6 |
| `shape` | `linear`, `radial`, `sweep` or `glow` |
| `angle` | 0 to 359, where 0 goes up and 90 to the right |
| `image` | As in [Images](/api/images). Can be a GIF |
| `fit` | `cover`, `contain` or `tile` |

Anything else is refused.

## Export files

The JSON export has:

| | |
|---|---|
| `format`, `version` | `"switchboard"` and `1` |
| `exported` | When, as Unix time |
| `app` | The version that made it |
| `cdn` | Where the images were |
| `user` | `{id, name}` |
| `bio`, `background` | Only if they were set |
| `fields` | `[{id, name, type, order}]` |
| `alters` | `[{id, name, avatar, banner, background, subid, parent, flags, proxy_name, proxies, fields}]`, where `fields` is `{field ID: {type, data}}` |
| `fronting` | `[{alter, start, end}]`. An `end` of 0 is still in front |
| `folders` | `[{id, name, color, desc, parent, counted, alters}]` |
| `tags` | Empty in new files. Those in old ones become folders |
| `groups` | `[{id, kind, name, all, alters}]`, the [permission groups](/api/groups) |
| `friends` | `[{id, name, groups}]` |
| `discord` | `{tag, tag_on, show_pronouns}` |
| `images` | `[{collection, name, url, data}]`. `data` is base64, and only there if the images were put into the file |

Lists are in the order that the person gave them. Early files don't have `groups`, `friends`, `discord`, `bio` or `background`.

### Compressed NBT

The same as gzipped [NBT](https://minecraft.wiki/w/NBT_format), the format known from Minecraft, in much less space. Names start with a capital letter, such as `Alters`. What makes it small:

- IDs are four numbers. After an ID was said once, things refer to it by its place in the list.
- `Fronting` is three columns, `Alter`, `Start` and `Length`. Each start counts from the one before, and a length of -1 is still in front.
- One's own images are five numbers: 0 for an avatar, 2 for another image or 1 for only its name, and then the four of the ID.
- Whatever is empty is left out.

The code is in `lib/dart/codecs/switchboard_format.dart`.
