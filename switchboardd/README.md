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

# Docker

Jenkins makes the image `git.zontreck.com/packages/switchboardd`:

| Tag | |
|---|---|
| `latest` | The stable version, from `master` |
| `dev` | The newest build of `develop`, for the testing server |

Give each a database of its own. The server updates the tables when it starts, and there is no way back to an older version from that but a backup.

# Settings

Accounts, passwords and tokens belong to Atlantis, and images to its sub-CDN. The API is described in [API.md](API.md).

| Environment | |
|---|---|
| `SB_MSQL_HOST`, `SB_MSQL_USER`, `SB_MSQL_PASS`, `SB_MSQL_NAME` | **Needed.** The database (MariaDB). `--dbhost`, `--dbuser`, `--dbpass` and `--dbname` do the same, but other processes can see arguments |
| `ATLANTIS_TOKEN` | **Needed.** An access token made in Atlantis with "Check who is signed in", for the product `switchboard`. Keep it secret |
| `ATLANTIS_URL` | `https://atlantis.zontreck.com` unless set |
| `ATLANTIS_PRODUCT` | `switchboard` unless set |
| `CDN_URL` | `https://cdn.systemswitchboard.com` unless set |
| `ATLANTIS_DATA` | `true` or `false`: whether this server tells Atlantis how much data people have here, and deletes it when they ask for that there. Unless set, builds of `develop` don't, and all others do. See below |
| `APNS_KEY`, `APNS_KEY_ID` | For notifications on iPhones, see below |
| `APNS_TEAM_ID` | `74RFEKP7R5` unless set |
| `FCM_ACCOUNT`, `FCM_APP` | For notifications on Android, see below |

On the CDN there must be the collections `avatars` and `images`, the latter for banners and everything else. Everyone can download from them, and everyone signed in can upload to them, any number of files, with the types `image/png` and `image/gif`. Images in any other format are turned into PNG: by the app when people upload them, and by the migration below. To allow another format, add it to both collections, to `Images.kept` in the app and to `KEPT_FORMATS` in the migration.

# Notifications

Phones hear of what Astara Studios announces in Atlantis. Every five minutes the server asks for new notices at `/notices/all`, which are those to everyone and about any published product, and at `/notices?product=switchboard`, which also has those about Switchboard while it isn't published there. One that is in both is sent once. In the app, under Settings, Notifications, people choose whether they want updates, which are the notices of that kind, and alerts, which are all others.

They also hear of friend requests, and of front changes of friends if both sides turned that on. A front has to be left alone for a minute first.

Notices from before the first start aren't sent, nor any that are over or older than a day. Links to Patreon and Ko-fi are left out, as the app stores don't allow them. Without the settings below, everything else works, and phones aren't asked for permission.

**iPhone and iPad.** On [developer.apple.com](https://developer.apple.com/account/resources/authkeys/list), a key with Apple Push Notifications service, for sandbox and production. One key works for all apps of the team, so BugVault's can be used. `APNS_KEY` is the output of `base64 < AuthKey_….p8 | tr -d '\n'`, and `APNS_KEY_ID` its ID.

**Android.** In the [Firebase console](https://console.firebase.google.com), an Android app with the package name `com.zontreck.switchboard`, which can be in the same project as BugVault. `FCM_APP` is the output of `base64 < google-services.json | tr -d '\n'`, and `FCM_ACCOUNT` that of a private key's file, from Project settings, Service accounts. The app gets what it needs from the server, so it doesn't have to be built again.

The `.p8` file and the private key are secrets. The server says at its start whether notifications are on, and later if Apple or Google refuse one.

# Moving the images to the CDN

Images used to be in the database, in `Avatars` and `Images`. To move them, back up the database, start this version once so that it updates the tables, and then run this with the same settings in the environment:

```bash
switchboardd --migrate-images
```

In Docker, that is `docker compose exec switchboardd switchboardd --migrate-images`. The image has no shell.

It asks for the Atlantis sign-in of a developer or admin, checks that the CDN lets them with a tiny test upload, which it deletes again, and otherwise only says what it would do. With `--apply` it copies everything, saying so every 25 images. It shows problems at once, and stops after five images in a row that failed. It converts the old WebP images to PNG, checks that each image arrived whole, and points alters, descriptions and folders to the CDN. `Avatars` go to the collection `avatars`, and `Images` to `images`. It can be run again at any time, and leaves the old tables alone.

Once all is well, `--delete-old-images` empties the old tables. It refuses if anything isn't on the CDN.

# Accounts with another ID in Atlantis

Accounts that were imported into Atlantis kept their ID. Whoever was in Atlantis before, with the same username, has another one there, and would find nothing in Switchboard. When they sign in, the server moves everything of the old account to the ID that they have in Atlantis, and removes the old account. What they made since stays. It says so in its log.

Only the username tells that the two are the same person. Nobody can change theirs in Atlantis, and accounts that were deleted there are erased here before anybody is moved, so a name can't be taken over that way. But whoever registers the name of an old account that was never imported gets that account, so **import all of them before opening the server to others**. The log names whoever signs in and isn't moved. It never happens with a personal access token, or if the old account is banned.

Images that are on the CDN already are still shown, but belong to the old ID there. `--migrate-images --apply`, see above, moves them to the new one, whether or not they are still in the old tables: it copies them, checks that they arrived whole, points alters and folders there, and then deletes them under the old ID. The server remembers which IDs those are in `MovedAccounts`, and nobody else's files are touched. A backup of the database from before that points to the deleted ones, so run it again after restoring one.

# When somebody deletes their Atlantis account

The server asks Atlantis every ten minutes who did, and erases everything that it has about them, and the account itself. This needs Atlantis 0.28.0 or later; with an older one it says that it couldn't, and goes on trying.

**The first time, that also goes for everyone who deleted their account before, and it can't be undone.** To see who that would be, stop the server first and run this version once with `--list-deleted`, which erases nothing.

Images are on the sub-CDN, which has to be told to do the same: update it to 0.28.0, and start it with `DELETE_FILES_WITH_ACCOUNT=true`. See `docs/SUB-CDN.md` in Atlantis.

# When somebody has their data deleted, but keeps their account

Under Account, "Your data", Atlantis shows people how much each app has of them, and lets them delete it for one app. This needs Atlantis 0.36.0 or later; with an older one the server says so in its log, and tries again every ten minutes.

- **How much there is:** the server measures it in the database, and tells Atlantis everything when it starts and once a day, and every hour what changed. The size is that of all values, without what the database needs around them. Items are alters, fronts, folders, and fields that people made themselves. Images aren't in it, as the sub-CDN tells of those itself.
- **Deleting:** the server always has a question open at Atlantis, so it hears of a request within seconds. It erases the same as for a deleted account, and then confirms it. What fails isn't confirmed, and is tried again every minute. Whoever comes back starts anew. Of somebody who is banned, the ID is kept, so that the ban stays.
- The request log can't be told apart by people. It is deleted after a day, as always.

**Only one server may do this for a product**, as Atlantis can't tell them apart: a second one would replace what the first says, and confirm deletions that the first hasn't heard of. So the testing server, which has the same product, leaves it to the other, and **keeps what somebody has there**. The server says at its start whether it does this. Whoever runs another server with an Atlantis that already has one for this product has to set `ATLANTIS_DATA=false`, or give theirs a product of its own.

After restoring a backup, whoever had their data deleted since it was made is back, and Atlantis doesn't ask again. Atlantis shows them that there is data again, and they can have it deleted once more.

# After moving to Atlantis

- `PasswordHash` and `PasswordSalt` in `users` aren't used any more. When every account is in Atlantis, drop them: `ALTER TABLE users DROP COLUMN PasswordHash, DROP COLUMN PasswordSalt;`
- `FoldersBefore0009` and `FolderEntriesBefore0009` are folders as they were before migration 0009. Drop them when nobody misses anything.

# Tests

```bash
docker run -d --rm --name sb-test-db -e MARIADB_ROOT_PASSWORD=test -e MARIADB_DATABASE=switchboard -p 127.0.0.1:33306:3306 mariadb:11.4
TEST_DB_PORT=33306 dart test
```
