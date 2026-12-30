# Discord bot

The Switchboard bot sends your Discord messages as your alters, and shows who is fronting.

| Page | |
|---|---|
| [Proxying](/discord/proxying) | Modes, proxy tags, names and DMs |
| [Commands](/discord/commands) | Everything the bot understands |
| [Fronting on your profile](/discord/profile) | Linked roles |
| [Running the bot yourself](/backend/bot) | For those with their own server |

## Linking your account

1. Use `/link` in Discord. The bot answers with a code.
2. In the app, open *Settings → Account → Discord* and enter it.
3. The app shows a confirmation. Press **Enter confirmation** below the bot's message, and give it that.

Both sides are needed, so that nobody can link an account that isn't theirs. The code works for ten minutes.

> [!WARNING]
> Never enter a code that somebody else gave you. They could post as your alters.

> [!IMPORTANT]
> Permission groups are for the app. On Discord, anybody can use `/front` for a linked account, and look up who sent a proxied message. Changes in the app reach the bot within a minute.

## What the bot can't do

- Change your own bio, avatar or banner. Discord doesn't let bots do that.
- Proxy stickers, polls, forwarded messages, voice messages, messages over 2000 characters, or the first post of a forum thread. They stay as they are.
- Send files over 10 MB, or 50 and 100 MB in servers with boost level 2 and 3.
