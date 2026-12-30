# API

> [!CAUTION]
> Misuse of the API can destroy data, usually that of one account. With an administrator's token, it can be everybody's. Understand your code before you run it.

> [!IMPORTANT]
> If your app or service will use one of the official servers for other people, ask the development team for permission first. For trying things out, use [your own server](/backend). A script for your own account can use an [access token](/api/auth).

## Servers

| Address | |
|---|---|
| `https://api.systemswitchboard.com` | Production |
| `https://apitest.systemswitchboard.com` | Testing. Has a copy of the data, and is reset now and then |

All paths in these pages come after that address, such as `https://api.systemswitchboard.com/version`.

## Pages

| Page | Endpoints |
|---|---|
| [Signing in](/api/auth) | `/auth/check` |
| [Errors and limits](/api/errors) | |
| [Server information](/api/server) | `/version`, `/sync/policy`, `/robots.txt` |
| [Users](/api/users) | `/user`, `/bio`, `/background`, `/wipe` |
| [Alters](/api/alters) | `/alters`, `/alter` |
| [Fields](/api/fields) | `/fields`, `/field` |
| [Fronting](/api/fronting) | `/fronting` |
| [Folders](/api/folders) | `/organize`, `/folder` |
| [Friends](/api/friends) | `/friends`, `/shared` |
| [Permission groups](/api/groups) | `/groups` |
| [Notifications](/api/notifications) | `/push` |
| [Discord](/api/discord) | `/discord` |
| [Import](/api/import) | `/import` |
| [Images](/api/images) | On the CDN |
| [Data formats](/api/formats) | Field values, backgrounds, colors, export files |
| [Removed endpoints](/api/removed) | What older documentation mentions |

## Requests

Bodies are JSON objects. IDs are UUIDs, and times are Unix time in seconds, unless a page says otherwise.

```bash
curl https://api.systemswitchboard.com/alters?count=50 \
  -H "Authorization: Bearer atp_your_token"
```

## Replies

Almost every reply looks like this:

```json
{
  "success": true,
  "reason": "",
  "path": "/version",
  "type": "GET",
  "id": "0dbdda6e-68d1-486d-82c4-ed3bd359ab44",
  "data": {}
}
```

| | |
|---|---|
| `success` | Whether it worked. **Go by this**, not by the HTTP status, which is 200 for most errors |
| `reason` | An [error code](/api/errors) if it didn't. If it did, sometimes a few words, which can change |
| `path`, `type` | The path and method of the request |
| `id` | Names this request in the server's log. Also in the header `X-SB-Ray` |
| `data` | What you asked for. The pages here only show this part. It is missing if there is nothing to say |

> [!NOTE]
> A path that doesn't exist answers with status 400 and the text `Invalid Request`, without JSON.
