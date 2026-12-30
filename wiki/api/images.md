# Images

Images aren't on the Switchboard server. They are on the CDN, at `https://cdn.systemswitchboard.com`. The app uploads there directly, with the same token as for Switchboard.

| | |
|---|---|
| `PUT /files/{collection}/{account ID}/{name}` | Upload, with the file as the body and its `Content-Type` |
| `GET /files/{collection}/{account ID}/{name}` | Download. Needs no token |
| `GET /files/{collection}/{account ID}` | List one's own |
| `DELETE /files/{collection}/{account ID}/{name}` | Delete |

- The collections are `avatars`, and `images` for everything else.
- Files are `image/png` or `image/gif`. Convert anything else to PNG first.
- Names have up to 64 lowercase letters, digits, dashes and underscores, and start with a letter or a digit. The app uses a new UUID for each.

> [!NOTE]
> Uploading takes the access token of somebody who signed in. Personal access tokens (`atp_`) are for the Switchboard server only.

## How they are referred to

`avatar`, `banner` and the `image` of a background are one of:

| | |
|---|---|
| Empty | None |
| An `https` address | That image. Avatars on the CDN always go by their address |
| A name | The owner's image in the collection `images`: `<CDN>/files/images/<account ID>/<name>` |

Anybody can open an image if they have its address.
