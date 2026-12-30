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
  - Guild Install scopes: `bot`, `applications.commands`. Permissions: View Channels, Manage Messages, Manage Webhooks (`536880128`). When it starts, the bot adds what is missing here itself. It can't change a custom install link.
  - Servers that have the bot without these permissions can open `https://discord.com/oauth2/authorize?client_id=<application ID>&scope=bot+applications.commands&permissions=536880128`, or turn them on for its role under Server Settings → Roles.
  - User Install scope: `applications.commands`.
- **OAuth2** (only for linked connections): copy the client secret for `DISCORD_CLIENT_SECRET`, and add the redirect `<PUBLIC_URL>/callback`. The bot sets **Linked Roles Verification URL** under General Information to `<PUBLIC_URL>/connect` itself when it starts.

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
| `AUTO_UPDATE` | `false` turns automatic updates off, see below |

The web server only speaks http, so put a reverse proxy with https in front of it. If `DISCORD_CLIENT_SECRET` changes, people have to use `/connect` again.

### 4. Run

```sh
docker run -d --restart unless-stopped --env-file bot.env -p 127.0.0.1:8080:8080 -v switchboard-bot:/app/data git.zontreck.com/packages/switchboard:latest
```

`latest` is the stable version, from `master`. `dev` is the newest build of `develop`, for testing. Don't run both with the same `BOT_TOKEN`, as both would answer. When going back from `dev` to `latest`, the data stays, but the program is the stable one again.

Without Docker there are installers for Windows and Macs, and a program for Linux, which need nothing else. They are the product `switchboardbot` in Atlantis. The Windows and Mac ones put "Switchboard Bot" among the apps, which runs in a window of its own. The first start makes the file `bot.env` for the settings above, says where it is, and ends: fill it in, and start the bot again. Environment variables win over that file.

Or build it: `dotnet build -c Release`, and then run `Main/bin/Release/net10.0/switchboard`.

Without Docker, the bot keeps its data in `Data` in the current directory if there is such a directory, and otherwise in `Switchboard Bot` in `~/Library/Application Support` (Mac), `%LOCALAPPDATA%` (Windows) or `~/.local/share` (Linux). Keep it private.

### Automatic updates

Every ten minutes the bot looks for a newer version. It downloads that, checks that it starts, shows "Installing an update" as its activity, and restarts 30 seconds later.

| | Where from | What counts as newer |
|---|---|---|
| In Docker | The image `git.zontreck.com/packages/switchboard`, with the tag that the container was made from | A higher build number, so every build of `master` for `latest`, and of `develop` for `dev` |
| Otherwise | The newest published release of `switchboardbot` in Atlantis | A higher version, such as 0.4.2 after 0.4.1 |

- Downloaded versions are in `updates` in the data directory. So a container goes on with the newest one when it is restarted or made anew. Docker isn't involved, and the bot needs no access to it.
- A version that was started three times without getting online isn't used any more. For that, something has to start the bot again when it ends, such as Docker's restart policy above.
- To stay on a version, set `AUTO_UPDATE` to `false`. Builds made with `-c Debug`, and those without a build number, never update.
- In Docker, only the bot itself is updated this way. For updates of .NET and the system, pull the image now and then.
- Downloads are checked against the hash that the registry or Atlantis gives, and on Macs they have to be signed by Astara Studios. Whoever can push that image, or publish that product, decides what the bots run.

For releases to reach them, `switchboardbot` has to be a product in Atlantis, and one of the `CDN_OPEN_PRODUCTS` there, as the bots don't sign in.

### Building the installers

`tools/bot-build.sh` builds the programs for all systems, on any of them. Then `tools/bot-macos.sh` makes the Mac installers, on a Mac, and `tools/windows-installer.ps1 -Bot` the Windows one, on Windows. Jenkins does all that. The icon is in `Icon`; the other files there are made from the `.svg`.

## Commands

| | |
|---|---|
| `/link`, `/unlink` | Link the Discord account to a Switchboard account, or undo it |
| `/proxymode off\|tags\|front\|sticky` | Which messages are sent as an alter, see below |
| `/proxy`, or `/p` for short | Send one message as an alter. Works in DMs too |
| `/front [user]` | Who is fronting for someone |
| `/whois`, and **Who is this?** in the menu of a message | The profile of the alter who sent it |
| **Delete proxied message** in the menu of a message | Only for the person who sent it |
| `/systemtag [tag] [shown]` | What goes after the name of every alter, or whether it is shown. Without options, it says what it is now |
| `/connect`, `/disconnect` | Show who is fronting on the Discord profile, in servers with a [linked role](#who-is-fronting-on-the-profile) |
| `/server` | Choose another API server |

| Mode | Messages without proxy tags |
|---|---|
| `off`, `tags` | Stay as they are |
| `front` | Are from whoever came to the front last |
| `sticky` | Are from whoever was proxied last, whether or not they are fronting. Until there is somebody, it goes by the front |

In all but `off`, proxy tags choose any alter, also one who isn't fronting: with the tag `A:text`, `A: hello` is from that alter. In `sticky` it stays with them until the tags of another one are used. `/proxy` follows the same rules, and works in `off` too. Its `alter` option switches as well.

Start a message with `\` to keep it from being proxied. If several proxy tags match, the longest wins.

Links belong to the API server that was chosen when `/link` was used. A person's own `/server` choice comes first, then that of the Discord server, then the default.

## In DMs

People have to add the bot to their **account**, not only to a server: open its install link, and choose "Add to My Apps". Then `/proxy` is there in every DM and group DM, also where the bot isn't. The others there don't need the bot.

- `/proxy message:Hello` sends as whoever is fronting, or was last with `/proxymode sticky`, or by proxy tags. `/p` does the same. `alter:` chooses somebody else, and `attachment:` adds a file.
- The message is a card with the alter's name, avatar and color, from the bot. Discord shows above it who used the command.
- Messages that are simply typed stay as they are. A bot isn't told of those in other people's DMs, and Discord has no permission for that.

The only way around that would be the login token of the person's own account. Discord forbids apps to ask for it, and may close accounts that are used that way, so the bot doesn't.

## Who is fronting on the profile

Discord shows what a bot connected only on the profile of people who have a role that is linked to that bot, so `/connect` alone doesn't show anything. It takes three steps:

1. Once for each server, by somebody who can manage roles: **Server Settings → Roles**, choose or create a role, then **Links → Add requirement**, and choose the bot. It has to be in the server. The role needs no permissions.
2. Each person uses `/connect`, opens the link and allows it. The link is only for that person, and works for ten minutes, in any browser.
3. They open the menu at the name of the server, choose **Linked Roles**, and get the role.

If the bot isn't offered in step 1, look in its log for "Could not tell Discord where people connect", and see if `DISCORD_CLIENT_SECRET` and `PUBLIC_URL` are set.

This isn't one of Discord's profile widgets. Those are only for games that were claimed on Discord, which takes a page on Steam, so the bot can't have one.

## Limits

- **Bots can't change anyone's bio, avatar or banner**, with or without Nitro. Programs that do use the person's own login token, which breaks Discord's terms and can get the account banned. So who is fronting is shown as a linked connection on the profile, in servers with a linked role, and an alter's banner is the large image on their card.
- The linked connection follows the front within about a minute. Renamed alters, and accounts unlinked in the app, can take an hour.
- In DMs, bots can't create webhooks or delete other people's messages. `/proxy` answers there with a card instead, and that answer can only be deleted in the first 15 minutes.
- Stickers, polls, forwarded messages and voice messages can't be sent through a webhook. They stay as they are, and so do messages over 2000 characters, and the first post of a forum thread.
- Files can be up to 10 MB, or 50 MB and 100 MB in servers with boost level 2 and 3. If one is larger, the message stays as it is and the bot says so in a DM.
- Discord doesn't apply AutoMod or slow mode to webhooks.
- Anyone can look up who is fronting for a linked account with `/front`, and the profile of whoever sent a proxied message.
- It is known for 90 days who sent a proxied message.
- Changes made in the app reach the bot within a minute.
