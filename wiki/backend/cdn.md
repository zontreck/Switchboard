# Image CDN

Avatars and images are on a sub-CDN of Atlantis: one container that keeps files, and asks Atlantis about everybody. It can run on any computer.

## 1. Register it

In the Atlantis app, signed in as an administrator:

1. **Sub-CDNs → New sub-CDN**: the product Switchboard, any name and short name, and the public address, such as `https://cdn.example.com`. It shows a token, once.
2. Add two **collections** to it, with these exact short names:

| | `avatars` | `images` |
|---|---|---|
| Who uploads | Everyone with an account | Everyone with an account |
| Who downloads | Everyone | Everyone |
| Files of any type | Off | Off |
| Types of files | `image/png, image/gif` | `image/png, image/gif` |
| Largest file | As you like, such as 20 MB | As you like |
| Files per person | As you like, or any number | As you like, or any number |

> [!IMPORTANT]
> Everyone has to be able to download, as Discord and the app show images without signing in.

## 2. Run it

`.env`:

```bash
ATLANTIS_NODE_TOKEN=<the token>
```

`compose.yml`:

```yaml
name: switchboard-cdn

services:
  prepare-data:
    image: busybox:1.37
    restart: "no"
    user: root
    command: ["sh", "-c", "chown -R 65532:65532 /data"]
    volumes: ["./data:/data"]
    network_mode: none

  node:
    image: git.zontreck.com/packages/atlantis-node:latest
    restart: unless-stopped
    read_only: true
    cap_drop: [ALL]
    security_opt: ["no-new-privileges:true"]
    depends_on:
      prepare-data: { condition: service_completed_successfully }
    environment:
      ATLANTIS_URL: https://accounts.example.com
      ATLANTIS_NODE_TOKEN: ${ATLANTIS_NODE_TOKEN:?Set it in .env}
      DELETE_FILES_WITH_ACCOUNT: "true"
    ports: ["127.0.0.1:8091:8080"]
    volumes: ["./data:/data"]
```

```bash
docker compose up -d
```

It asks Atlantis for its collections every minute, so changes there need no restart.

> [!CAUTION]
> With `DELETE_FILES_WITH_ACCOUNT`, the files of everybody who deletes their account are deleted, too, about ten minutes later. That is what people expect, but there is no way to get them back.

Put [HTTPS](/backend/https) in front of it, and allow uploads as large as those in the collections.

For how apps use it, see [Images](/api/images).
