# Signing in

Accounts belong to Atlantis. Switchboard keeps no passwords and makes no tokens. Every request that needs an account has this header:

```
Authorization: Bearer <token>
```

## Personal access tokens

For scripts and bots. Make one in the app, under *Settings → Account → Access tokens*. It starts with `atp_`.

| Access | |
|---|---|
| `read` | Only `GET` requests. Others answer with `E1A04` |
| `write` | Everything on the own account |
| `admin` | Also reads the data of other accounts. Only administrators can make one |

They can't do anything to the account itself, and can't sign up phones for notifications.

## Access tokens of people

An app signs people in with Atlantis, at `https://atlantis.zontreck.com`, and sends the access token along to Switchboard.

| | |
|---|---|
| `POST /auth/login` | `username`, `password`, and `code` if there are two-factor codes. Without it, the error `second_factor_required` asks for one |
| `POST /auth/refresh` | `refresh_token`. Each works once, and is replaced |
| `POST /auth/logout` | `refresh_token` |

These are paths of Atlantis, not of Switchboard. An access token lasts 15 minutes.

## GET /auth/check

Whose token it is, and what it may do.

```json
{"user": "<account ID>", "username": "ann", "access": "write", "admin": false}
```

## If Atlantis can't be reached

Requests with a token then answer with status `503` and `E2A03`. The token may be fine, so try again later and **don't sign the person out**.

> [!NOTE]
> The server remembers for up to a minute that a token is good. A deleted token can work for that long.

"Admin" in these pages means a token with `admin` access, or a signed-in administrator.
