# 0.1.0

- Accounts, passwords and tokens are Atlantis' now. Removed `/auth/login`, `/auth/password`, `/auth/refresh`, `/auth/logout`, `/auth/tokens`, `/sync/key` and `PUT /user`
- Images are on the Atlantis sub-CDN. Removed `/images` and `/avatar`, and added `--migrate-images` and `--delete-old-images`
- Alters have a banner and an order: `PUT /alters/order`
- Folders are a real tree, an alter can be in several, and there are tags: `/organize`, `/folder`, `/tag`. Replaces `/folders`
- `/discord` for the proxy bot, with the proxy mode `sticky`, which goes on as whoever was proxied last
- Whoever deletes their Atlantis account is erased here too, within about ten minutes. `--list-deleted` shows who that would be
- `/import` takes a whole system as the app exports it
- What is filled in for an alter can have 1 MiB, as was meant, instead of 64 KiB. `GET /alters` ends a page early if it gets too large, so go by `done`
- Replies say how long they are, so that the app can show how much has arrived
- `/wipe` only takes `DELETE`
- Whoever has another ID in Atlantis than here gets their old account when they sign in, if the username is the same. `--migrate-images` moves their images on the CDN too
- A type of field for the Seal of Astara, which only employees can make, and only once. Imports leave it out for everybody else
- People see in Atlantis how much data they have here, and can have it deleted without deleting their account. `ATLANTIS_DATA` says whether a server does this
- Added tests

# 0.0.23

- Finished migrating over all server code
- Refactored the server to have a better structure with request routing, mostly for readability.

# 0.0.22

- Add `ClientUser`, alongside some basic changes
- Add `LazyResponse` which just adds a fromJson method to BasicResponse

# 0.0.21

- Move ServerFieldType from client app

# 0.0.20

- Refactor some factories to static methods
- Refactor to add "Server" before most type classes

# 0.0.19

- Migrate `/alters/{id}`

# 0.0.18

- Utilize typeCorrectJson in the server for decoding request payload.
- Migrate `/auth/password`

# 0.0.17

- Migrate `/fields`
- Migrate json helper code and network caching system

# 0.0.16

- Migrate `/wipe`
- Migrate the placeholder avatar png

# 0.0.15

- Migrate `/auth/refresh`

# 0.0.14

- Add response header: `X-Authorization-Expired`

# 0.0.13

- Migrate `/auth/check`

# 0.0.10

- Patch a error which occurred in the uuid impl

# 0.0.9

- Migrate over `/auth/login`
- Access tokens table now has a migration to update it. It no longer will store values that get encoded into the actual token.
