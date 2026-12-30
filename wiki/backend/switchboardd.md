# Switchboard server

`switchboardd` keeps the alters, fronts, folders, fields, friends and Discord links. It needs a MariaDB database, and an [Atlantis](/backend/atlantis).

## 1. Run it

`.env`:

```bash
DB_PASSWORD=<a new secret>
ATLANTIS_TOKEN=<the token that checks who is signed in>
```

`compose.yml`:

```yaml
name: switchboard

services:
  mariadb:
    image: mariadb:11.8
    restart: unless-stopped
    environment:
      MARIADB_DATABASE: switchboard
      MARIADB_USER: switchboard
      MARIADB_PASSWORD: ${DB_PASSWORD:?Set it in .env}
      MARIADB_RANDOM_ROOT_PASSWORD: "1"
    volumes: ["database:/var/lib/mysql"]
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 5s
      timeout: 5s
      retries: 30
      start_period: 20s

  switchboardd:
    image: git.zontreck.com/packages/switchboardd:latest
    restart: unless-stopped
    depends_on:
      mariadb: { condition: service_healthy }
    environment:
      SB_MSQL_HOST: mariadb
      SB_MSQL_USER: switchboard
      SB_MSQL_PASS: ${DB_PASSWORD:?Set it in .env}
      SB_MSQL_NAME: switchboard
      ATLANTIS_URL: https://accounts.example.com
      ATLANTIS_TOKEN: ${ATLANTIS_TOKEN:?Set it in .env}
      CDN_URL: https://cdn.example.com
    ports: ["127.0.0.1:8092:80"]

volumes:
  database:
```

```bash
docker compose up -d
```

Then this answers with the version:

```bash
curl http://127.0.0.1:8092/version
```

> [!WARNING]
> Keep the database in a volume, as here, and not in a folder of a Mac or Windows computer. Names of tables lose their capitals there, and the server fails to start with "Table 'switchboard.alters' doesn't exist".

![The server starting](/screenshot-2026-11-15-at-1.23.03-am.png =400x200){.decor-rounded .decor-shadow}

The server makes and updates its tables when it starts. `docker compose logs switchboardd` says how that went. Put [HTTPS](/backend/https) in front of it.

## Settings

| Environment | |
|---|---|
| `SB_MSQL_HOST`, `SB_MSQL_USER`, `SB_MSQL_PASS`, `SB_MSQL_NAME` | **Needed.** The database, on port 3306 |
| `ATLANTIS_TOKEN` | **Needed.** From Atlantis, with "Check who is signed in" |
| `ATLANTIS_URL` | Where accounts are. The official Atlantis unless set |
| `ATLANTIS_PRODUCT` | The short name of the product in Atlantis. `switchboard` unless set |
| `CDN_URL` | Where images are. The official CDN unless set |
| `ATLANTIS_DATA` | `true` or `false`: whether this server tells Atlantis how much data people have, and deletes it when they ask for that there. On unless set, except in `dev` images. Only one server for each product may do this |
| `APNS_KEY`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `FCM_ACCOUNT`, `FCM_APP` | For [notifications](/backend/notifications) |

It always listens on port 80 in the container. Change the left side of `ports` for another one outside.

## Which image

| Tag | |
|---|---|
| `latest` | The stable version |
| `dev` | The newest development build. Only for testing, with a database of its own |

## What it does by itself

| When | |
|---|---|
| Every 30 seconds | Sends notifications that are due |
| All the time | Hears from Atlantis who wants their data here deleted, deletes it, and confirms that. Needs Atlantis 0.36.0 |
| Every hour | Tells Atlantis for whom the amount of data changed, and once a day everything |
| Every 5 minutes | Looks for new notices in Atlantis |
| Every 10 minutes | Erases accounts that were deleted in Atlantis |
| Every hour | Deletes log entries older than a day, records of proxied messages older than 90 days, and phones that weren't used for about half a year |

There is no cron job to set up.
