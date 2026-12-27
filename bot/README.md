# Switchboard Discord bot

Sends Discord messages as the alter who wrote them, and shows who is fronting. It works with any [Switchboard API](../switchboardd/API.md) server that it has a token for.

- `LibSB`: the API client, and everything that doesn't need Discord.
- `Main`: the bot.
- `Tests`: run them with `dotnet test`. They use a Discord and a Switchboard server that only exist in memory.

## Setup

### 1. Discord Developer Portal

Create an application at <https://discord.com/developers/applications>.

- **Bot**: copy the token for `BOT_TOKEN`. Turn on the privileged intents **Message Content** and **Server Members**. Discord refuses the connection without them.
- **Installation**: allow both **User Install** and **Guild Install**. User Install is what makes `/proxy` work in DMs.
  - Guild Install scopes: `bot`, `applications.commands`. Permissions: View Channels, Manage Messages, Manage Webhooks (`536880128`).
  - User Install scope: `applications.commands`.
- **OAuth2** (only for linked connections): copy the client secret for `DISCORD_CLIENT_SECRET`, and add the redirect `<PUBLIC_URL>/callback`.

### 2. Administrator token

Sign in to the Switchboard App with an administrator's account, and open Settings → Account → Access tokens → New token, and choose **Administrator**. Atlantis shows the token (`atp_...`) only once. Use it for `SWITCHBOARD_TOKEN`.

This token can read every account, so keep it secret, and revoke it in the app if it leaks. The bot sends it only to the official servers and the default server, only over https, and never to an address from `/server user custom` or `/server guild custom`. For those servers, get a token from whoever runs them and put it in `SWITCHBOARD_TOKENS`.

### 3. Environment variables

| | |
|---|---|
| `BOT_TOKEN` | Required. The Discord bot token. `--token` does the same, but other processes can see arguments |
| `SWITCHBOARD_TOKEN` | Required for linking and proxying. The administrator token |
| `SWITCHBOARD_TOKENS` | Optional. Tokens for other servers: `{"https://api.example.com": "atp_..."}` |
| `DISCORD_CLIENT_SECRET` | Optional, for linked connections. Also the key that encrypts `connections.json` |
| `PUBLIC_URL` | Optional, for linked connections. The https address where browsers reach the bot's web server |
| `HTTP_PORT` | The port of that web server, `8080` if not set |

The web server only speaks http, so put a reverse proxy with https in front of it. If `DISCORD_CLIENT_SECRET` changes, people have to use `/connect` again.

### 4. Run

```sh
docker run -d --env-file bot.env -p 127.0.0.1:8080:8080 -v switchboard-bot:/app/data <image>
```

Or without docker: `dotnet build -c Release`, and then run `Main/bin/Release/net10.0/switchboard`. It keeps its data in `Data` in the current directory. Keep that directory private.

## Commands

| | |
|---|---|
| `/link`, `/unlink` | Link the Discord account to a Switchboard account, or undo it |
| `/proxymode off\|tags\|front` | Which messages are sent as an alter: none, those with proxy tags, or all |
| `/proxy` | Send one message as an alter. Works in DMs too |
| `/front [user]` | Who is fronting for someone |
| `/whois`, and **Who is this?** in the menu of a message | The profile of the alter who sent it |
| **Delete proxied message** in the menu of a message | Only for the person who sent it |
| `/connect`, `/disconnect` | Show who is fronting on the Discord profile |
| `/server` | Choose another API server |

Start a message with `\` to keep it from being proxied. If several proxy tags match, the longest wins.

Links belong to the API server that was chosen when `/link` was used. A person's own `/server` choice comes first, then that of the Discord server, then the default.

## Limits

- **Bots can't change anyone's bio, avatar or banner**, with or without Nitro. Programs that do use the person's own login token, which breaks Discord's terms and can get the account banned. So who is fronting is shown as a linked connection on the profile, and an alter's banner is the large image on their card.
- The linked connection follows the front within about a minute. Renamed alters, and accounts unlinked in the app, can take an hour.
- In DMs, bots can't create webhooks or delete other people's messages. `/proxy` answers there with a card instead, and that answer can only be deleted in the first 15 minutes.
- Stickers, polls, forwarded messages and voice messages can't be sent through a webhook. They stay as they are, and so do messages over 2000 characters, and the first post of a forum thread.
- Files can be up to 10 MB, or 50 MB and 100 MB in servers with boost level 2 and 3. If one is larger, the message stays as it is and the bot says so in a DM.
- Discord doesn't apply AutoMod or slow mode to webhooks.
- Anyone can look up who is fronting for a linked account with `/front`, and the profile of whoever sent a proxied message.
- It is known for 90 days who sent a proxied message.
- Changes made in the app reach the bot within a minute.
