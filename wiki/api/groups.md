# Permission groups

Since 0.4.2. They say what others can see of a system.

```json
{
  "id": "...",
  "kind": "custom",
  "name": "Close friends",
  "all": {"visible": true, "name": true, "front": true},
  "alters": {"<alter ID>": {"visible": false}}
}
```

| | |
|---|---|
| `kind` | `friends` is what new friends get, `everyone` is for all who are signed in, and `custom` for those that people make |
| `all` | Rules for all alters: `true` allows, and `false` doesn't |
| `alters` | Rules for single ones |

## Permissions

| | |
|---|---|
| `visible` | That the alter exists. Without it, nothing else about them is shown |
| `name`, `avatar`, `banner`, `background` | |
| `front` | Whether they are fronting, and since when |
| `description`, `color`, `pronouns` | The built-in fields |
| The ID of any other field | That field |
| `count` | How many alters there are. Only in `all` |
| `bio` | What they wrote about their system. Only in `all` |
| `app_background` | The background of their app. Only in `all` |

`background`, `app_background` and `bio` need 0.4.3.

## How they are decided

1. A friend's groups are asked in their order, and `everyone` last. Whoever isn't a friend only has `everyone`.
2. In each group, a rule for the single alter comes before the one in `all`.
3. The first rule that is found decides.
4. Without any, it is hidden.

## Endpoints

| | |
|---|---|
| `GET /groups` | All of them |
| `POST /groups` | `{name, copy?}`, where `copy` is the ID of another group to start from. `data` is `{id}` |
| `PATCH /groups/{id}` | `{name?, all?, alters?}`. Only changes the rules that are given, and `null` takes one away. `data` is the group |
| `DELETE /groups/{id}` | Only `custom` ones |

```json
{"all": {"front": true, "bio": null}, "alters": {"<alter ID>": null}}
```

This allows `front`, takes the rule for `bio` away, and all rules for one alter.
