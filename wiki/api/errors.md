# Errors and limits

If `success` is `false`, `reason` has one of these codes.

| Code | Meaning |
|---|---|
| `E0B00` | Something in the request is missing or wrong |
| `E0B01` | This path doesn't take that method |
| `E0B02` | Too large. With status 413 if the whole request is |
| `E0B03` | Too many of something, or too many attempts |
| `E1A00` | There is no such user |
| `E1A01` | Not signed in, or the token is wrong or expired |
| `E1A03` | The account is banned |
| `E1A04` | The token may not do this |
| `E2A03` | Atlantis couldn't be asked. Status 503. Try again later |
| `E3A00` | It doesn't exist, or isn't yours |
| `E3A01` | It isn't yours |
| `E3A04` | A folder can't go into itself, or into one below it |
| `E4A00` | A code for linking Discord is wrong or too old |
| `E9F00` | Something went wrong on the server. Often with status 500 |

> [!NOTE]
> A few older endpoints have words instead of a code, such as `already fronting` or `No such alter`. Show an unknown `reason` as it is, and don't rely on it.

## Limits

| | |
|---|---|
| Any request | 2 MiB |
| `POST /import` | 32 MiB |
| Alters | 20,000 in an import or an order |
| Fields of one alter, together | 1 MiB |
| Names of alters, fields and folders | 255 characters |
| Name on Discord | 64 characters |
| Folders | 2,000 |
| Permission groups | 100, with names up to 100 characters |
| Friends | 1,000 |
| Requests that wait for an answer | 200 |
| Phones for notifications | 20 |
| Bio | 10,000 characters |
| System tag | 60 characters |

A proxy in front of the server can have lower limits.
