# Running a server

You can run everything behind Switchboard yourself, for you alone or for friends.

## The parts

```
 Switchboard app ──┬──> Atlantis        accounts and signing in
                   ├──> switchboardd    alters, fronts, folders, friends
                   └──> image CDN       avatars and images

 switchboardd ─────┬──> Atlantis        "whose token is this?"
                   └──> MariaDB

 Image CDN ────────┴──> Atlantis        "whose token is this?"

 Discord bot ──────┴──> switchboardd
```

| Part | Needed? | Set up in |
|---|---|---|
| Atlantis | Yes. Nobody can sign in without it | [Atlantis](/backend/atlantis) |
| Image CDN | For avatars and images | [Image CDN](/backend/cdn) |
| switchboardd, with MariaDB | Yes | [Switchboard server](/backend/switchboardd) |
| Your own build of the app | Yes, see below | [Building the app](/develop/build) |
| Discord bot | No | [Discord bot](/backend/bot) |
| Notifications | No | [Notifications](/backend/notifications) |

> [!IMPORTANT]
> The app lets people choose another Switchboard server, but **not another Atlantis or CDN**: their addresses are fixed when the app is built, as people enter their password there. With your own Atlantis, you need your own build of the app.
>
> Your server can also use the official Atlantis, so that people keep their account and the normal app. For that it needs a token that only Astara Studios can make. Ask the development team.

## In which order

> [!NOTE]
> The images are made for Intel and AMD processors (`linux/amd64`). Docker Desktop on a Mac runs them, too, but slower. On a Raspberry Pi or another ARM server they don't run as they are.

1. Get a computer with an Intel or AMD processor, Docker and Compose, and a domain with three or four names, such as:

   | Address | For |
   |---|---|
   | `https://accounts.example.com` | Atlantis |
   | `https://cdn.example.com` | Image CDN |
   | `https://api.example.com` | Switchboard server |
   | `https://bot.example.com` | Discord bot. Only for linked roles |

2. Start [Atlantis](/backend/atlantis), and make a product and a token in it.
3. Start the [image CDN](/backend/cdn).
4. Start the [Switchboard server](/backend/switchboardd).
5. Put [HTTPS](/backend/https) in front of them.
6. [Build the app](/develop/build) with your addresses.
7. If you like, add [notifications](/backend/notifications) and the [Discord bot](/backend/bot).

Afterwards, read about [backups, updates and problems](/backend/upkeep).

> [!CAUTION]
> You keep personal things of other people. Keep secrets out of screenshots and repositories, keep the server up to date, and make backups. The terms and the privacy policy in the official images are those of Astara Studios. For a server that others use, [build your own image](/develop/containers) with your own.
