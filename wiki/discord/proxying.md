# Proxying

`/proxymode`, or the Discord page in the app, chooses which messages are sent as an alter:

| Mode | Messages with proxy tags | Other messages |
|---|---|---|
| `off` | Stay as they are | Stay as they are |
| `tags` | Are from that alter | Stay as they are |
| `front` | Are from that alter | Are from whoever came to the front last |
| `sticky` | Are from that alter, who then stays | Are from whoever was proxied last |

**Proxy tags** are set when editing an alter, one for each line. Write `text` where the message goes: with `A: text`, the message `A: hello` is from that alter. `[text]` works too. If several match, the longest wins.

Start a message with `\` to keep it from being proxied.

## Names

A **system tag** goes after the name of every alter, and pronouns can be shown in parentheses. Both are in the account settings. Names on Discord have up to 80 characters. If one doesn't fit, the pronouns are left out first, then the name is cut.

## In DMs

Add the bot to your **account**: open its install link and choose *Add to My Apps*. Then `/proxy` works in every DM and group DM. The bot answers with a card that has the alter's name, avatar and color. Messages that you simply type can't be proxied there, as Discord doesn't show them to bots.
