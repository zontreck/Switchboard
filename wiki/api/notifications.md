# Notifications

For phones and tablets, by way of Apple and Google. They tell of friend requests, front changes of friends, and what Astara Studios announces in Atlantis.

## Settings

| | |
|---|---|
| `GET /push` | What is turned on, and what the server can do |
| `PUT /push` | Any of the five settings, as `true` or `false`. What isn't given stays |

```json
{
  "ios": true,
  "android": {"project_id": "...", "sender_id": "...", "app_id": "...", "api_key": "..."},
  "updates": true,
  "alerts": true,
  "requests": true,
  "fronts": true,
  "share_fronts": false
}
```

| | At first | |
|---|---|---|
| `updates` | On | Notices of the kind "update" in Atlantis |
| `alerts` | On | All other notices |
| `requests` | On | Somebody wants to be a friend |
| `fronts` | On | Front changes of friends |
| `share_fronts` | Off | Whether friends hear of one's own |

`ios` says whether iPhones can get any, and `android` is what Android signs up with, or `null`. That isn't secret.

> [!NOTE]
> The settings are like this since 0.4.3. Before, there were only `switchboard` and `system`, and `PUT` needed both. The new server still knows them: they are `updates` and `alerts`.

## Phones

| | |
|---|---|
| `POST /push/devices` | `{platform, token, sandbox?}`, where `platform` is `ios` or `android`. At every start of the app |
| `DELETE /push/devices` | `{token}`, before signing out |

Personal access tokens can't do this. A phone that the app wasn't opened on for about half a year is forgotten.

## When a front change is sent

All of this has to be true:

1. Whoever fronts has `share_fronts` on, and `tell_front` for that [friend](/api/friends).
2. The friend has `fronts` on, and `hear_front` for them.
3. The [permission groups](/api/groups) show the friend that alter, and their fronting. If the name is hidden, the notification says so.
4. What the friend may see is different from last time.

It is sent once nothing changed for a minute, and only the newest one is kept. Imports don't send any.

A **friend request** is announced once a day at most for the same two people.
