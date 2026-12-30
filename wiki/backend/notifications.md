# Notifications

Without this, everything else works, and phones aren't asked for permission.

> [!IMPORTANT]
> Apple and Google only let whoever publishes an app send notifications to it. So this is only possible with [your own build](/develop/build) of the app, under an app ID of your own.

## iPhone and iPad

1. At [developer.apple.com](https://developer.apple.com/account/resources/authkeys/list), make a key with Apple Push Notifications service, for sandbox and production.
2. Turn the key into one line of text:

   ```bash
   base64 < AuthKey_XXXX.p8 | tr -d '\n'
   ```

3. Set these for the [Switchboard server](/backend/switchboardd):

| | |
|---|---|
| `APNS_KEY` | What that command printed |
| `APNS_KEY_ID` | The ID of the key |
| `APNS_TEAM_ID` | Your team's ID |

## Android

1. In the [Firebase console](https://console.firebase.google.com), add an Android app with your package name.
2. Under *Project settings → Service accounts*, make a private key.
3. Turn both files into one line of text each, the same way:

   ```bash
   base64 < google-services.json | tr -d '\n'
   ```

4. Set these:

| | |
|---|---|
| `FCM_APP` | That of `google-services.json` |
| `FCM_ACCOUNT` | That of the file with the private key |

The app gets what it needs from the server, so it doesn't have to be built again.

> [!CAUTION]
> The `.p8` file and the private key are secrets.

The server says at its start whether notifications are on, and later if Apple or Google refuse one. What is sent, and to whom, is under [Notifications in the API](/api/notifications).
