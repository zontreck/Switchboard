# Running the Discord bot

How people use it is under [Discord bot](/discord).

## 1. At Discord

Create an application at [discord.com/developers](https://discord.com/developers/applications).

- **Bot**: copy the token for `BOT_TOKEN`. Turn on the privileged intents **Message Content** and **Server Members**. Discord refuses the connection without them.
- **Installation**: allow both **User Install** and **Guild Install**. When it starts, the bot adds the scopes and permissions itself. It needs View Channels, Manage Messages and Manage Webhooks. It can't change a custom install link.
- **OAuth2**, only for showing the front on profiles: copy the client secret for `DISCORD_CLIENT_SECRET`, and add the redirect `https://bot.example.com/callback`.

If a server has the bot without its permissions, open this with your application ID:

```
https://discord.com/oauth2/authorize?client_id=<application ID>&scope=bot+applications.commands&permissions=536880128
```

## 2. A token for Switchboard

Sign in to the Switchboard app as an administrator, and make a token under *Settings → Account → Access tokens*, with the access **Administrator**. It starts with `atp_`.

> [!CAUTION]
> This token can read everybody's system. Keep it secret, and delete it in the app if it leaks.

## 3. Run it

`.env`:

```bash
BOT_TOKEN=<from Discord>
SWITCHBOARD_TOKENS={"https://api.example.com": "atp_..."}
DISCORD_CLIENT_SECRET=<from Discord>
PUBLIC_URL=https://bot.example.com
```

`compose.yml`:

```yaml
name: switchboard-bot

services:
  bot:
    image: git.zontreck.com/packages/switchboard:latest
    restart: unless-stopped
    env_file: .env
    ports: ["127.0.0.1:8080:8080"]
    volumes: ["data:/app/data"]

volumes:
  data:
```

```bash
docker compose up -d
```

> [!IMPORTANT]
> The bot uses the official server unless somebody chooses another. In your Discord server, somebody who manages it uses `/server guild custom` with your address **before** people use `/link`. In DMs, each person uses `/server user custom`. The address has to be `https`, and has to be in `SWITCHBOARD_TOKENS`.

## Settings

| Environment | |
|---|---|
| `BOT_TOKEN` | **Needed.** From Discord |
| `SWITCHBOARD_TOKENS` | Tokens for your own servers: `{"https://api.example.com": "atp_..."}` |
| `SWITCHBOARD_TOKEN` | The token for the official servers. It is never sent to an address that somebody entered in Discord |
| `DISCORD_CLIENT_SECRET`, `PUBLIC_URL` | For showing the front on profiles. If the secret changes, people have to use `/connect` again |
| `HTTP_PORT` | The port of its web server. `8080` unless set |
| `AUTO_UPDATE` | `false` turns automatic updates off |

## Updates

The bot looks for a newer version every ten minutes, checks it, and restarts with it. In Docker it uses the tag that the container was made from: `latest` is stable, and `dev` the newest development build. It needs no access to Docker for that. Pull the image now and then anyway, for updates of the system in it.

> [!WARNING]
> With automatic updates, your bot runs what Astara Studios releases. If you changed the bot, turn them off.

## Without Docker

There are installers for Windows and Mac, and a program for Linux, as the product Switchboard Bot in [Atlantis](https://atlantis.zontreck.com). The first start makes a file `bot.env` for the settings, says where it is, and ends. Fill it in, and start the bot again.
