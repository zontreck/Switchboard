# Contributing

## Where things are

| Folder | |
|---|---|
| `lib/` | The app, in Flutter. `lib/pages` has the screens, and `lib/dart` accounts, storage, images and importing |
| `lib/web.dart`, `lib/pages/website` | The website |
| `switchboardd/` | The server, in Dart. `lib/server/routes` has the API, and `lib/migrations.dart` the tables |
| `bot/` | The Discord bot, in C# |
| `cli/`, `tools/` | Programs and scripts for building |
| `installers/` | The installers |
| `test/`, `switchboardd/test/`, `bot/Tests/` | Tests |

Accounts are not in here: that is [Atlantis](/backend/atlantis). Its source isn't public yet, and will be opened once it has proven stable.

## Tests

The app:

```bash
flutter test
```

The bot, in the folder `bot`:

```bash
dotnet test
```

The server needs an empty MariaDB database. `switchboardd/README.md` says how to start one with Docker and run the tests.

## Rules

- **Send changes to `develop`.** Only releases and tested code are merged into `master`.
- Know and understand your code, and test it before you send it. Drafts are fine.
- Tests along with a change are welcome.
- Using AI is highly discouraged. As a starting point or a second pair of eyes it is fine, but not for the whole change.
- What you contribute becomes the property of Switchboard, under the GPL, version 3 or later. CC0 files stay CC0.

`CONTRIBUTING.md` in the source has the full text, and is what counts.

## Changing the API

- Values are only added to replies, so that older apps go on working.
- New error codes belong on [Errors](/api/errors), and new addresses in `switchboardd/API.md` and here.
- Changes of the tables go into a new migration. Never change one that was released.

## Reporting something

Bugs and ideas go to [BugVault](https://bugvault.zontreck.com), not to this wiki. Please report security problems privately to the team, and not in public.
