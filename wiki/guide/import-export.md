# Import and export

## Export

*Settings → Account → Export* saves everything in one file: alters, front history, fields, folders, permission groups, the names of your friends, your bio, backgrounds and Discord settings.

| Format | |
|---|---|
| JSON | Readable, and for use with other programs |
| Switchboard | The same in much less space, as compressed NBT |

Both can be imported again. The images are **links** in the file, unless you choose to put avatars or images into it. All avatars, and all other images, can also be saved as ZIP files.

> [!CAUTION]
> Anybody who has the file can read it. If your images are only links in it, they are gone from it once you delete them, or your account.

## Import

*Settings → Account → Import* takes an export from:

| App | |
|---|---|
| Switchboard | Both formats |
| Octocon | A full export, which has the front history. **Avatars can't come along**, as the server they were on is permanently offline |
| PluralKit | |
| Ourcana | Old and new formats, also ZIP files with pictures |

The app finds out which one it is, and shows what is in it before anything changes.

- **Add what's missing** (Switchboard files) only adds what isn't there. Importing the same file twice is fine.
- **Add to my system** (other apps) adds everything, so importing the same file twice adds everything twice.
- **Replace everything** deletes what you have now first. With a Switchboard file, your images and Discord links stay. With one from another app, they are deleted, too.

Importing makes nobody a friend. Friends from the file are listed under *Friends Found In Import Data*, where you can ask them again. They get their permission groups back once they accept.

For what is in the files, see [Data formats](/api/formats).
