# Switchboard Server

This package contains the server code for Switchboard. As such, some functions may not be appropriate to call from the client mobile app.

# Building

This project was converted from php to dart, and building it is very simple.

Firstly, start your terminal session in the root project, Switchboard, and run the following commands to build this project.

```bash

flutter pub get
dart run cli/generate_build_inf.dart

cd switchboardd

dart pub get
dart compile exe -o switchboardd cli/switchboardd.dart
```

# Settings

Accounts, passwords and tokens belong to Atlantis, and images to its sub-CDN. The API is described in [API.md](API.md).

| Environment | |
|---|---|
| `SB_MSQL_HOST`, `SB_MSQL_USER`, `SB_MSQL_PASS`, `SB_MSQL_NAME` | The database (MariaDB) |
| `ATLANTIS_TOKEN` | **Needed.** An access token made in Atlantis with "Check who is signed in", for the product `switchboard`. Keep it secret |
| `ATLANTIS_URL` | `https://atlantis.zontreck.com` unless set |
| `ATLANTIS_PRODUCT` | `switchboard` unless set |
| `CDN_URL` | `https://cdn.systemswitchboard.com` unless set |

On the CDN there must be a collection `images`, that everyone can download from and everyone signed in can upload to, with the types `image/png` and `image/gif`. Images in any other format are turned into PNG: by the app when people upload them, and by the migration below. To allow another format, add it to the collection, to `Images.kept` in the app and to `KEPT_FORMATS` in the migration.

# Moving the images to the CDN

Images used to be in the database, in `Avatars` and `Images`. To move them, back up the database, start this version once so that it updates the tables, and then run, with the same settings (in Docker: `docker exec -it`):

```bash
switchboardd --dbhost=... --dbuser=... --dbpass=... --dbname=... --migrate-images
```

It asks for the Atlantis sign-in of somebody who is staff, and only says what it would do. With `--apply` it copies everything, converting the old WebP images to PNG, checks that each image arrived whole, and points alters, descriptions and folders to the CDN. It can be run again at any time, and leaves the old tables alone.

Once all is well, `--delete-old-images` empties the old tables. It refuses if anything isn't on the CDN.

# When somebody deletes their Atlantis account

The server asks Atlantis every ten minutes who did, and erases everything that it has about them, and the account itself. This needs Atlantis 0.28.0 or later; with an older one it says that it couldn't, and goes on trying.

**The first time, that also goes for everyone who deleted their account before, and it can't be undone.** To see who that would be, stop the server first and run this version once with `--list-deleted`, which erases nothing.

Images are on the sub-CDN, which has to be told to do the same: update it to 0.28.0, and start it with `DELETE_FILES_WITH_ACCOUNT=true`. See `docs/SUB-CDN.md` in Atlantis.

# After moving to Atlantis

- `PasswordHash` and `PasswordSalt` in `users` aren't used any more. When every account is in Atlantis, drop them: `ALTER TABLE users DROP COLUMN PasswordHash, DROP COLUMN PasswordSalt;`
- `FoldersBefore0009` and `FolderEntriesBefore0009` are folders as they were before migration 0009. Drop them when nobody misses anything.

# Tests

```bash
docker run -d --rm --name sb-test-db -e MARIADB_ROOT_PASSWORD=test -e MARIADB_DATABASE=switchboard -p 127.0.0.1:33306:3306 mariadb:11.4
TEST_DB_PORT=33306 dart test
```
