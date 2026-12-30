# Building the server and the bot

You only need this to change something, or to put your own terms and privacy policy into the server. Otherwise use the ready images: see [Running a server](/backend).

## The server

You need Dart 3.13.7 or later (Flutter has it), and Docker for the image.

1. Put your own terms and privacy policy into `assets/tos.md` and `assets/privacypolicy.md`.
2. In the folder of the source:

   ```bash
   flutter pub get
   ```

   ```bash
   dart run cli/generate_build_inf.dart
   ```

   This puts the version and the policies into the server's source, so do it before building the image.
3. Build the image:

   ```bash
   docker build -t my-switchboardd switchboardd
   ```

4. In your `compose.yml`, use `my-switchboardd` as the `image`.

Without Docker, in the folder `switchboardd`:

```bash
dart pub get
```

```bash
dart compile exe -o switchboardd-server cli/switchboardd.dart
```

It takes the same [settings](/backend/switchboardd) from the environment.

## The bot

The image, in the folder of the source, not in `bot`:

```bash
docker build -t my-switchboard-bot .
```

> [!IMPORTANT]
> Set `AUTO_UPDATE=false` for it, or it replaces itself with the official version.

Without Docker, you need the .NET 10 SDK:

```bash
tools/bot-build.sh
```

makes one program for each system in `outputs/bot`. Name a platform to build only that: `linux-x64`, `windows-x64`, `macos-arm64` or `macos-x64`.

For running it, see [Running the Discord bot](/backend/bot).
