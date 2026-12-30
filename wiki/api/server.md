# Server information

None of these need a token.

## GET /version

```json
{"product": "Switchboard API Server (switchboardd)", "version": "0.4.2+2000000636", "backend": "0.1.0"}
```

`version` is the version of Switchboard that the server was built from, and `backend` that of the API. The app asks for this before signing in.

## GET /sync/policy

The terms of service and the privacy policy, in Markdown.

```json
{"enabled": true, "tos": "...", "privacy": "..."}
```

A server without any answers with only `{"enabled": false}`.

## GET /robots.txt

Plain text that asks search engines to stay away.
