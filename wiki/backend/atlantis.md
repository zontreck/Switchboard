# Atlantis

Atlantis keeps the accounts: names, passwords, two-factor codes and access tokens. Switchboard has none of that, and asks Atlantis whose token it was handed.

It is a stack of small services behind one gateway:

| Service | |
|---|---|
| gateway | The only one that can be reached from outside |
| auth | Accounts, signing in, access tokens |
| cdn | Products, and the list of image CDNs |
| license, sync, ca | License keys, temporary storage, certificates. Switchboard doesn't use them, but the gateway expects them |
| migrate, prepare-data | Run once at each start, and end |
| mariadb | The database |

> [!NOTE]
> The source of Atlantis isn't public yet. It will be opened once it has proven stable. You don't need it to run Atlantis: the images are public, and everything else is on this page.

## 1. Settings

Make a folder, such as `atlantis`, and in it a file `.env`:

```bash
MARIADB_PASSWORD=<secret 1>
MARIADB_ROOT_PASSWORD=<secret 2>
CA_KEY_PASSPHRASE=<secret 3>
BOOTSTRAP_ADMIN_USERNAME=admin
BOOTSTRAP_ADMIN_EMAIL=you@example.com
BOOTSTRAP_ADMIN_PASSWORD=<secret 4>
```

Make a new secret for each with:

```bash
openssl rand -hex 24
```

and let nobody else read the file:

```bash
chmod 600 .env
```

> [!NOTE]
> The administrator is made at the first start, if there is none yet. You can empty `BOOTSTRAP_ADMIN_PASSWORD` afterwards.

## 2. Compose file

`compose.yml`, in the same folder:

```yaml
name: atlantis

x-database: &database
  DB_HOST: mariadb
  DB_PORT: "3306"
  DB_NAME: atlantis
  DB_USER: atlantis
  DB_PASSWORD: ${MARIADB_PASSWORD:?Set it in .env}

x-token-keys: &token-keys
  AUTH_JWKS_URL: http://auth:8080/auth/.well-known/jwks.json
  LICENSE_JWKS_URL: http://license:8080/license/.well-known/jwks.json

x-service: &service
  restart: unless-stopped
  read_only: true
  cap_drop: [ALL]
  security_opt: ["no-new-privileges:true"]
  depends_on:
    migrate: { condition: service_completed_successfully }
  healthcheck:
    test: ["CMD", "/app/server", "--healthcheck"]
    interval: 10s
    timeout: 5s
    retries: 5
    start_period: 10s

services:
  # Makes the folders, and gives them to the services.
  prepare-data:
    image: busybox:1.37
    restart: "no"
    user: root
    command:
      - sh
      - -c
      - cd /data && mkdir -p mariadb auth-keys license-keys ca-keys cdn
        && chown -R 65532:65532 auth-keys license-keys ca-keys cdn
        && chmod 700 auth-keys license-keys ca-keys
    volumes: ["./data:/data"]
    network_mode: none

  mariadb:
    image: mariadb:11.8
    restart: unless-stopped
    depends_on:
      prepare-data: { condition: service_completed_successfully }
    command:
      - --default-time-zone=+00:00
      - --character-set-server=utf8mb4
      - --collation-server=utf8mb4_unicode_ci
    environment:
      MARIADB_DATABASE: atlantis
      MARIADB_USER: atlantis
      MARIADB_PASSWORD: ${MARIADB_PASSWORD:?Set it in .env}
      MARIADB_ROOT_PASSWORD: ${MARIADB_ROOT_PASSWORD:?Set it in .env}
    volumes: ["./data/mariadb:/var/lib/mysql"]
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 5s
      timeout: 5s
      retries: 30
      start_period: 20s

  migrate:
    image: git.zontreck.com/packages/atlantis-migrate:latest
    restart: "no"
    depends_on:
      mariadb: { condition: service_healthy }
    environment: *database

  auth:
    <<: *service
    image: git.zontreck.com/packages/atlantis-auth:latest
    environment:
      <<: [*database, *token-keys]
      SIGNING_KEY_PATH: /keys/auth-ed25519.key
      BOOTSTRAP_ADMIN_USERNAME: ${BOOTSTRAP_ADMIN_USERNAME:-}
      BOOTSTRAP_ADMIN_EMAIL: ${BOOTSTRAP_ADMIN_EMAIL:-}
      BOOTSTRAP_ADMIN_PASSWORD: ${BOOTSTRAP_ADMIN_PASSWORD:-}
    volumes: ["./data/auth-keys:/keys"]

  license:
    <<: *service
    image: git.zontreck.com/packages/atlantis-license:latest
    environment:
      <<: [*database, *token-keys]
      SIGNING_KEY_PATH: /keys/license-ed25519.key
    volumes: ["./data/license-keys:/keys"]

  cdn:
    <<: *service
    image: git.zontreck.com/packages/atlantis-cdn:latest
    environment:
      <<: [*database, *token-keys]
      CDN_DATA_DIR: /data
      CDN_ACCEL_PREFIX: /_protected_cdn
    volumes: ["./data/cdn:/data"]

  sync:
    <<: *service
    image: git.zontreck.com/packages/atlantis-sync:latest
    environment:
      <<: [*database, *token-keys]

  ca:
    <<: *service
    image: git.zontreck.com/packages/atlantis-ca:latest
    environment:
      <<: [*database, *token-keys]
      CA_KEY_DIR: /keys
      CA_KEY_PASSPHRASE: ${CA_KEY_PASSPHRASE:?Set it in .env}
    volumes: ["./data/ca-keys:/keys"]

  gateway:
    image: git.zontreck.com/packages/atlantis-gateway:latest
    restart: unless-stopped
    depends_on:
      auth: { condition: service_healthy }
      license: { condition: service_healthy }
      cdn: { condition: service_healthy }
      sync: { condition: service_healthy }
      ca: { condition: service_healthy }
    environment:
      TRUSTED_PROXIES: ${TRUSTED_PROXIES:-}
      AUTH_UPSTREAM: auth:8080
      LICENSE_UPSTREAM: license:8080
      CDN_UPSTREAM: cdn:8080
      SYNC_UPSTREAM: sync:8080
      CA_UPSTREAM: ca:8080
    ports: ["127.0.0.1:8090:80"]
    volumes: ["./data/cdn:/srv/cdn:ro"]
```

Start it:

```bash
docker compose up -d --wait
```

Then this answers with `"status":"ok"`:

```bash
curl http://127.0.0.1:8090/healthz
```

> [!NOTE]
> The port can only be reached from the same computer. That is intended: put [HTTPS](/backend/https) in front of it. If your proxy isn't on a private network, enter its address as `TRUSTED_PROXIES` in `.env`, or everybody seems to come from the same place and shares one limit on tries to sign in.

## 3. Set it up

Do this once HTTPS works. Atlantis is managed with its own app, for Mac, Windows and Linux: download it at [atlantis.zontreck.com](https://atlantis.zontreck.com). On its sign-in page, open **Server**, enter your address, and sign in as the administrator from `.env`.

1. **Settings**: enter the **public address**, such as `https://accounts.example.com`. The pages for managing and deleting accounts need it. There you also choose who can register.
2. **Products → New product**: the name `Switchboard`, and the short name `switchboard`. Under *Change*, turn off **Needs a license**.
3. **Access tokens → New token**: choose **Check who is signed in**, and the product Switchboard. It starts with `atl_` and is only shown once. This is `ATLANTIS_TOKEN` for the [Switchboard server](/backend/switchboardd).

> [!CAUTION]
> Keep this token secret. Don't mistake it for the personal access tokens (`atp_`) that people make for themselves.

## Accounts

| Role | |
|---|---|
| user | Everybody |
| tester | For the reviewers of app stores. Can't change the password or delete the account |
| developer | Also manages versions and sends notices |
| admin | Everything. Also counts as administrator in Switchboard |

More roles can be made under *Roles*. Changing a role or freezing an account counts at once. In Switchboard it can take a minute.

- People register in the Switchboard app, if you allow it, or you make their account under *Accounts*.
- New usernames need at least 5 characters, and can't be too much like those of employees and administrators.
- Atlantis sends no email. If somebody forgets their password, you set a new one under *Accounts*.
- People can delete their account themselves, at `/account/delete`. Switchboard then erases what it has about them, usually within ten minutes.

## Notices

What you send under *Notices* reaches phones as [notifications](/backend/notifications): the kind "update" to those who want app updates, and all others to those who want system alerts.
