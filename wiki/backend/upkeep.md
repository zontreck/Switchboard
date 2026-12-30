# Backups, updates and problems

## Backups

| Part | What to keep |
|---|---|
| Atlantis | All of `data/`, and `.env`. Without `data/auth-keys`, everybody is signed out. Without `CA_KEY_PASSPHRASE`, its certificate authorities are lost |
| Image CDN | `data/` and `.env` |
| Switchboard server | The database, and `.env` |
| Discord bot | The volume, and `.env` |

A database should be saved with a dump, not by copying files while it runs:

```bash
docker compose exec -T mariadb sh -c 'exec mariadb-dump -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" --single-transaction "$MARIADB_DATABASE"' > backup.sql
```

Backups have personal things of other people in them. Keep them encrypted, and delete old ones.

## Updates

```bash
docker compose pull
```

```bash
docker compose up -d
```

> [!CAUTION]
> The Switchboard server and Atlantis change their tables when a new version starts. **There is no way back to an older version except a backup**, so make one first.

Update the servers before the app: a new app can need something that an old server doesn't have.

## Problems

| What you see | Why |
|---|---|
| `ATLANTIS_TOKEN is not set`, and the server ends | See [Switchboard server](/backend/switchboardd) |
| Signing in works, but then nothing loads, with `E1A01` | The app and the server use different Atlantis servers, or the token is for another product |
| `Table 'switchboard.alters' doesn't exist` | The database is in a folder of a Mac or Windows computer. See [Switchboard server](/backend/switchboardd) |
| `E2A03`, or status 503 | The Switchboard server can't reach Atlantis. Try `ATLANTIS_URL` from that computer |
| `E0B02`, or status 413, when importing | A proxy allows less than 32 MB. See [HTTPS](/backend/https) |
| Images can't be uploaded | The collections `avatars` and `images` are missing, or don't allow the type or size. After a change, wait a minute |
| The bot says that somebody isn't linked | They used `/link` with another server. See [Discord bot](/backend/bot) |
| Too many tries to sign in, for everybody at once | Atlantis takes your proxy for one person. Set `TRUSTED_PROXIES` |

Each reply of the Switchboard server has an `id`, which is also in its log if something went wrong.

## Coming from an old server

For whoever ran a server from before Atlantis:

1. **Back up the database.**
2. In the Atlantis app, open *Accounts → Import*, and import the table `users` as SQL or CSV. People keep their ID and password. Import everybody **before** opening the server to others: whoever registers the name of an account that wasn't imported gets that account.
3. While the new Switchboard server is stopped, see whose data it would erase because their account was deleted in Atlantis. This erases nothing:

   ```bash
   docker compose run --rm switchboardd --list-deleted
   ```

4. Start it. It updates the tables.
5. Move the images to the CDN. This asks for the Atlantis sign-in of a developer or administrator, and only says what it would do:

   ```bash
   docker compose exec switchboardd switchboardd --migrate-images
   ```

   With `--apply` it copies them. It can be run again at any time. When all is well, `--delete-old-images` empties the old tables.
