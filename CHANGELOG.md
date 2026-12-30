# 0.4.4

## ADD:

- [x] Accessibility settings. One switch turns off the shatter animation when a Seal of Astara is tapped, so that the seal is only drawn anew in its place. Another turns off the animation of seals altogether. The switch for the fronting glow animations is there too
- [x] A new type of field, only for employees: the Seal of Astara. There is one at most, and it is shown without a title. Each alter can have it in four sizes, at the top, below the name, among the fields or at the bottom, and on the left, in the middle or on the right

## CHANGE:

- [x] Progress bars no longer have the Atlantis logo as a style. Those that had it are bars now, with the same progress

# 0.4.3

## ADD:

- [x] Editing an alter has three tabs: Bio, Custom fields and Folders. The folders are a tree with check boxes and a search. They can be collapsed, and while scrolling, the ones you are in stay at the top. With Liquid Glass, every folder in it is glass
- [x] Tags are folders now. The ones there are became folders at the top, with the same alters
- [x] A button above the list of alters hides the folders
- [x] On the Fronting and History pages, the menu (hold, or the three dots) can correct when somebody fronted. On the History page it can also remove an entry, and in the list of alters it can add a time that is missing
- [x] A new type of field: a list of colors, in one or more rows. They can be dragged into another order or row, can have names, and the names can be listed too. A field with a single color can be changed into one, and keeps the color
- [x] The appearance settings say how lists of colors look: joined strips, circles, squares, or squares that follow Rounded Borders
- [x] A new type of field: a progress bar. When editing an alter, its style (bar, blocks, dots, liquid or ring), size, colors and animation can be chosen
- [x] Employees can choose the Atlantis logo as a progress bar, drawn as far as the progress. Tapping it breaks the app to pieces, draws all of the logo anew, and puts everything back
- [x] Long text wraps in the text boxes when editing an alter
- [x] The appearance settings have a section for the navigation bar: which pages are on it, and in which order
- [x] A bio about the whole system, in the account settings. Friends see it if a permission group allows "Your bio", exports have it, and imports from other apps bring their description of the system along
- [x] Employees have the Seal of Astara next to their name among friends, in requests and when somebody is searched for
- [x] Tapping a friend opens their profile, with their bio, who is fronting and their alters. The button next to them says what they can see, and swiping to the right removes them
- [x] When editing an alter, they can be added to permission groups and removed from them
- [x] Backgrounds for the whole app, and for the page of each alter: a color, a gradient, an image or a GIF that moves, with and without Liquid Glass. They can be darkened, so that text stays readable
- [x] Permission groups say who sees the background of the app behind your system, and those of alters. New friends see them. Whoever wasn't shown the banner isn't shown the background either
- [x] Exports have the backgrounds, and importing brings them back
- [x] ProxyBot: adds the permissions it needs to its default install settings at Discord when it starts, so that servers it is added to give them
- [x] Notifications of friend requests, on iPhone, iPad and Android
- [x] Notifications when the front of a friend changes. Both have to want it: whoever fronts shares it, and the friend turns it on. Each can be turned on and off for all friends, and for single ones in their profile or in the notification settings. They only have what permission groups let the friend see, and come once nothing changed for a minute
- [x] The notification settings tell system alerts from app updates, and can also be opened on computers
- [x] Server Endpoint : `PUT /background`
- [x] Atlantis shows people how much data they have in Switchboard, and can delete it for them while they keep their account, under Account, Your data. Whoever is banned stays banned
- [x] Website: a link to BugVault in the menu, on the features page and in the FAQ, for bugs and requests

## CHANGE:

- [x] Creating an account asks for a username of at least 5 characters, as Atlantis does
- [x] With Liquid Glass, buttons, switches, sliders, chips and choosers are glass too, check boxes in the settings are switches, and the cards in the settings no longer have a dark shadow around them
- [x] Choosing a color works fully again everywhere, also by typing its code
- [x] In permission groups, what is allowed is green, and what isn't is red
- [x] ProxyBot: when it may not proxy in a channel, it says which permissions are missing, and whether the server or only that channel refuses them, with a link that gives them
- [x] Website: friends with permission groups, folders, images in Markdown, exports, and imports from Ourcana and PluralKit are listed as features, and no longer as plans. Ko-Fi buttons open Ko-Fi

# 0.4.2

## ADD:

- [x] When editing an alter, only the folders and tags they are in are shown. "Add" lists all of them, with a search
- [x] Employees of Astara Studios have no limit on images, and Support Us tells them that a subscription gives them nothing more
- [x] Employees have the Seal of Astara next to their name, as in BugVault
- [x] A system tag, which goes after the name of every alter on Discord. It has its own page in the account settings, and can be turned off there
- [x] ProxyBot: `/systemtag` sets the same tag
- [x] A setting on the Discord page shows the pronouns of alters in parentheses after their name on Discord
- [x] Exports have the system tag and the setting for pronouns, and importing brings them back
- [x] Friends, by username. They have to accept, and whoever is declined isn't told. What friends show can be seen from the list of friends
- [x] Permission groups say what others can see: the name, avatar, banner, fronting, number of alters, and every field, each allowed, not allowed, or not set. A single alter can be shown in part, or hidden completely
- [x] A friend can have several groups, in any order. The highest one that says something decides, and what none of them allows is hidden. New friends get the group Friends, and Everyone is for all who are signed in. "See what they see" shows it beforehand
- [x] Friends see all alters by default, but not who is fronting, or fields that you made yourself. Nobody else sees anything, not even how many alters there are
- [x] The account page shows how many alters there are, and how many of them others are told about
- [x] Alters, folders and tags can be left out of the number that others see. Folders can count again what the folder above leaves out
- [x] A profile picture, which is that of the Atlantis account. It is shown in the menu, to friends, and when somebody is searched for
- [x] Exports have the permission groups and the names of friends. Importing makes nobody a friend: they are under "Friends Found In Import Data", and get their groups back once they accept
- [x] Server Endpoints : `/friends`, `/groups` and `/shared`
- [x] Server Endpoint : `/discord/settings`

## CHANGE:

- [x] `/user/{name}` no longer tells everybody how many alters somebody has, or which fields
- [x] Fonts can be chosen again. The app asked for access to all files, which phones don't give. The system's file dialog needs no permission, so the app no longer asks for any, and Android's `MANAGE_EXTERNAL_STORAGE` is gone
- [x] Fonts can be loaded from a web address again, and a file that isn't a font is refused
- [x] The folders and tags of an alter are at the very bottom of their profile
- [x] The website always shows the links to the privacy policy and the terms, and has them at the end of every page
- [x] ProxyBot: servers can link a role to the bot, which Discord needs to show who is fronting on a profile. `/connect` says how
- [x] ProxyBot: the link of `/connect` is made for whoever asked. It also works if the phone comes back from Discord in another browser, and uses the Switchboard server that was chosen where the command was used
- [x] ProxyBot: the page after `/connect` only says that it is connected if Discord took it, and the log has Discord's reason if it didn't

# 0.4.1

## ADD:

- [x] Whoever was in Atlantis before the old accounts were imported finds their alters again
- [x] The Discord bot updates itself, also in Docker. It says so in its activity, and restarts 30 seconds later
- [x] The Docker images of the bot and of the server, which is now `switchboardd`, have the tags `latest` for master and `dev` for develop. The bot updates itself from the tag it was started from
- [x] The Discord bot has its own icon, installers for Windows and Macs, and a program for Linux
- [x] Server Endpoint : `/discord`, which will handle all actions and operations related to linking a discord account.
  - [x] Bot Link Code
  - [x] App Confirmation Code
  - [x] Ability to unlink if desired.
  - [x] Ability to store discord user preferences to the SB Account. For instance, proxy mode, etc.
- [x] Sign in and register with an Atlantis account, with two-factor codes, and links to its account pages
- [x] Access tokens from Atlantis can be made and deleted in the account settings
- [x] An image browser. Images can go into descriptions, avatars and banners, which alters now have
- [x] Folders in folders, and tags. An alter can be in several
- [x] Folders and tags are in the list of alters, to open, with the path to where you are. They slide in and out, and on phones the first in the list goes up a level. A setting shows them as buttons above the list instead
- [x] Settings for the list of alters: only show alters in their folders, folders at the top, folders by name, and whoever is fronting at the top, also above the folders
- [x] Saving an alter shows their profile, not the list
- [x] A new page for fields: drag them into order, and choose the type when making one. It says when what is filled in won't fit a new type
- [x] Everything can be exported as one file: as JSON, or as compressed NBT for Switchboard itself. Avatars, banners and images are links to the CDN in it, or, if wanted, avatars and images can each be put into the file. See `lib/dart/codecs/switchboard_format.dart` for what is in it
- [x] All avatars, and all other images, can be saved as ZIP files, named after the alters that use them
- [x] Exports and imports show every step, and how far along each is
- [x] One import for every format. It finds out by itself whether a file is from Switchboard, Octocon, Ourcana or PluralKit, and shows what is in it before anything changes. Importing a Switchboard file again only adds what is missing. Needs the server of this version
- [x] Ourcana imports work with the newer formats too: graphs, and ZIP files with pictures. They bring custom fields and nested tags along, and something missing no longer stops them
- [x] Long profiles can be saved: up to 1 MiB for each alter instead of 64 KiB
- [x] Signing out works on Macs too after changing to a build that was signed in another way, and doesn't wait for Atlantis
- [x] Avatars on Octocon's CDN, which is permanently offline, are never asked for. An import says beforehand that they can't come along
- [x] Imports from other apps no longer get stuck without front history or tags, and no longer do some things twice
- [x] Search by name, text, folder or `#tag`
- [x] The app icon fills its whole shape on every system, and the desktop app is called “Switchboard” with a capital S
- [x] Sort alters by name or by fronting, or arrange them by hand
- [x] Liquid Glass theme, in the appearance settings
- [x] Computers have a layout of their own: a sidebar, a grid, a profile next to it, dragging, and keyboard shortcuts
- [x] ProxyBot: the new proxy mode “sticky” goes on as whoever was proxied last, whether or not they are fronting, until the tags of somebody else are used. `/p` is short for `/proxy`, and its answers in DMs show the avatar
- [x] ProxyBot: proxying in servers and DMs, profile cards, and who is fronting as a linked connection. See `bot/README.md`
- [x] Notifications on phones for what Astara Studios announces in Atlantis, about Switchboard or system-wide. Each can be turned off in the settings
- [x] "Support Us" in the menu: four monthly subscriptions to support development
- [x] In the apps from the App Store, Mac App Store and Google Play, people can have 7,000 avatars and 7,000 other images. The subscriptions raise both to 15,000, 30,000, 60,000, and no limit. Other copies have no limit

## CHANGE:

- [x] Network based code moved to `switchboardd` library & daemon project.
- [x] Images are stored on the Atlantis sub-CDN. `switchboardd --migrate-images` moves the old ones, and turns WebP into PNG
- [x] The app no longer stores passwords
- [x] Switchboard has new terms and a new privacy policy, which say what it really keeps. Those of Atlantis cover the account
- [x] Deleting the Atlantis account erases everything in Switchboard too
- [x] Feedback opens BugVault in the app store on phones and Macs, and Atlantis elsewhere. Apple devices need its App Store number in `lib/feedback.dart` for that, and open Atlantis until then
- [x] No more gap between a fronting alter and their glow
- [x] The Octocon export names the start of a front as the import does
- [x] The Mac app and its disk image are signed and notarized. Instead of the `.app.tgz` there is an installer, and a package for the Mac App Store
- [x] Windows has an installer
- [x] Jenkins uploads the Linux app and the installers to Atlantis: `master` as a release, `develop` for staff
- [x] LibAC is at least 1.6.0, for exact 64-bit numbers in browsers
- [x] The Mac app may write to files that people choose, for exports
- [x] Updated all packages. Android builds with API 37, and with the Kotlin support built into its Gradle plugin
- [x] Build numbers are 2000000000 and the number of commits, and `cli/generate_build_inf.dart` writes them. They used to be dates, which would have gone down in January
- [x] Jenkins builds know their branch even when git only calls it `HEAD`. Without that, test versions couldn't use the testing server
- [x] Every version uses the production server, unless somebody chooses another. Test versions used the testing server before

## REMOVE:

- [x] All ads, their settings, and the first page that asked about them

# 0.4.0

## ADD:

- [x] NetCord is now a dependency of the ProxyBot
- [x] A way for the code to detect origin source code branch
  - The repository now contains a code generator, which will fill out the template file seen in `lib/dart/sbproj.dart`. That file will be regenerated every build. The app will check against `SBProject.BRANCH` to know your current branch. This will inform it what URL to use! Additionally, the `SBProject.isProduction` flag will inform the app's Onboarding process whether your current and past environments have changed. If they have, it will ask you if you would like to switch to a different database.
- [x] A developer settings menu
- [x] A way to change the active server URL
  - This now enables self-hosting.
- [x] Add to `.gitignore`: `lib/sbproj.dart`
- [x] Depend on the Switchboardd project for the server APIs

## CHANGE:

- [x] Changed Discord Bot Library from DSharpPlus to NetCord
- [x] Prior to build 0810262004, the bot used `Microsoft.Extensions.Hosting`, and the `Hosting` packages of NetCord. These have been removed due to a lack of documentation clearly describing details like, how to set the bot token, or how to set the Bot's Activity Presence, which we use to display the version.
- [x] API Server now uses Composer to make things a lot simpler, but also far more professional.
- [x] Fix macos file selector
- [x] Fixes some list tile shapes to be rounded.
- [x] Add commit short code to the developer settings screen.
- [x] Update `glow_containers` package back to the live version after our pull request was merged.
- [x] Fix the scroll view on the Onboarding Server select screen.
- [x] Begin server overhaul to clean up the API, and split the functions out so they can be invoked easier. For instance, the `/user/` endpoint is designed to return the User folders and fields, and the user creation method is designed to do this as well. It would be easiest to move this to a function instead of having duplicated code.

## REMOVE:

- [x] DSharpPlus is no longer a dependency of the ProxyBot
- [x] Bot and backend no longer use a PreSharedKey, this is a move that aligns best with accepting custom server urls. Instead, the server's administrator (Level 99 or 100) will need to generate an Access Token that is explicitly set to never expire, and has a scope of 'Administrator'. The access token must be set when you enable the custom server.
- [x] Template file `lib/sbproj.dart` is no longer included. It needs to be generated at build time using `cli/generate_build_inf.dart`
- [*] The Patreon and Ko-Fi Links were removed due to demands from app stores. They demanded we use in-app purchases instead of linking to a third-party. The links will be restored if we can ever manage to convince Apple and/or Google that we should be allowed to link to those services, to allow users to support as as Creators, without receiving anything of value.
- [x] Moved some networking code out of the client project and into the server's library project.

# 0.3.7+0809260000

## ADD:

- [x] C# Project for Discord bot.

## CHANGE:

- [x] Codebase now uses two languages.
- [x] Discord Bot no longer written in dart.
- [x] Prototype bot switched over to a C# codebase.
- [x] Implemented the `is_Admin` check in the backend code.
- [x] Fixed a bug where the `/version` endpoint was missing the `reason` entry.
- [x] Updated the build chain for the proxy bot after switching away from dart for that part of the project.
- [x] FIX: PluralKit imports were broken, reported by Discord user `queerpunkrocker`.

## REMOVE:

- [x] Mineral has been removed as a package dependency. After numerous failures to get it to work, we decided to move on and use a different language.

# 0.3.6+0720262149

## ADD:

- [x] ci: Generate a macOS package dmg and stylize it a little bit.

## CHANGE:

- [x] Attempt to fix platform specific bug introduced in Android when fixing the permissions related to file browsing on iOS.
- [x] Update links on the switchboard website.
- [x] Mac builds now will be both dmg and tgz. Due to Apple's increased security.
- [x] Fix #20: There are now two controls in the Appearance settings to control text overflow. Replace with dots, or animate.

# 0.3.5+0719261955

## ADD:

- [x] Missing Terms of Service link on the login page
- [x] More gitignore entries

## CHANGE:

- [x] Fix #17: Text spacing on navigation pages was difficult for some users to read.
- [x] Fix #19
  - [x] Fix network permissions on MacOS
  - [x] Fix file access permissions on MacOS
  - [x] Fix file browser on iOS
- [x] Added a missing purpose string for location services (A dependency appears to require this)

# 0.3.4+0715261946

## ADD:

- [x] Extremely basic implementation of a singlet mode
- [x] iOS and macOS build information

## CHANGE:

- [x] Fix a bug with some field types that might cause them to not update when interacted with.

# 0.3.3+0715260059

## ADD:

- [x] PluralKit exports are now partially supported.
- [x] Ourcana exports are now partially supported.
- [x] Proper account settings that now indicate username, ID, access level, alter count, etc.
- [x] New Endpoint: `/auth/password` which accepts ANY HTTP call except for GET. This changes the account password.
- [x] Ability to change user password. (#12 & #11)
- [x] Font Library WIP button has been added to the Change Font menu.

## CHANGE:

- [x] Fix a typo on the Login screen
- [x] Temporarily disable the wipe account debug option in the Settings menu. Part of restructuring the settings menu, to prevent accidental account wiping. (#11)
- [x] #11, new, nicer UI for the Settings. Old Settings page has been moved and renamed.
- [x] Make the app drawer scrollable
- [x] Ads Settings now reflects the new ad count limit, which I changed to no more than 4 every 2 minutes.
- [x] Backend server will now recognize Auth level 8 as being banned
- [x] `/user` can now be called without a Username. This returns the currently authenticated user.
- [x] `NetworkInterface.getUser` will now supply the authentication token to the server for retrieval of information on the Account Settings page.
- [x] Fix bug on Web App that disallowed uploading images
- [x] Completely redesign the Font changing menu

# 0.3.2+0711261047 HOTFIX

## CHANGE:

- [x] Fix #14: Login failure banner cannot be dismissed.
- [x] Register button no longer hides.
- [x] Removed the checkboxes from the register page, since they are redundant. The TOS and Privacy Policy have already been agreed to long before this page is reached.
- [x] Move copy avatar url to the dialog actions for the image in the editor
- [x] [HOTFIX] Fixed a bug reported by Discord user Liv, who could not import from Octocon. Problem was Octocon sometimes sets the Comment Field to null. The app expected it to either always be a blank string, or always have something set. This is a edge case.

# 0.3.1+0710261437

## ADD:

- [x] Implement extremely basic discord connectivity for the bot
- [x] Basic non-functional version of the `/link` command. Does nothing for now.
- [x] Search bar to the Alters page
- [x] Open edit alter from fronting page
- [x] Request #2: Change the way Preview works, and move the button to be a single button for the entire page

## CHANGE:

- [x] Bot is now built using `bin/bot.dart`, as `server.dart` has been renamed and repurposed. The original purpose, was that this dart file would be the backend server, but we went with PHP for that instead.
- [x] Updated version of bot API: Mineral to 5.0.0
- [x] Fixes the requestAltersList loop for larger systems
- [x] Fixes another bug in `NetworkInterface.requestAltersList` which prevented the Web App specifically from loading the entire alters list for larger systems.
- [x] Attempt to fix the WebApp text alignment
- [x] Implement requested feature (#7), ability to turn off the glow animations
- [x] Fix #10: Reset default will now clear the custom font.

# 0.3.1+0705260030

## ADD:

- [x] Missing Proxy info to alters
- [x] Migration of proxy information

# 0.3.0+0704261942

## ADD:

- [x] Adds a `Delete Alter` button to the edit alter page
- [x] Delete Alter now has a confirmation dialog!
- [x] Network Interface binding for delete alter `NetworkInterface.deleteAlter(alterId)`
- [x] Long press menu with fronting options and a delete option + confirmation dialog
- [x] Roadmap: 1.0 Release will include Encryption of the database.Not sure yet what this will look like implementation-wise.
- [x] API bindings for interacting with folders on the server.
  - [x] Patch - LazyResponse
  - [x] DELETE - LazyResponse
  - [x] PUT - LazyResponse
  - [x] POST - FolderResponse
  - [x] GET - FoldersResponse
- [x] Migration for tags

## CHANGE:

- [x] Add spacing to the edit alter page between the Copy Avatar Permalink button and the Show Alter ID button.
- [x] Update all icons to use new Logo from The Asterism Theatre
- [x] HARD RESET OF DATABASE: All migrations have been squashed down, indexes redone.
- [x] `NetworkInterface.putNewUser` will now return a `S2CLazyResponse` instead of a `S2CUserResponse`. This is because on registration, it does not return the full Fields list like a UserResponse would.
- [x] Rip out UUID from `Octocon Format`, replacing with Strings.
- [x] Move all instances of File Picker to a dedicated handler, fixing the Web App.

# 0.2.0+0630262333

## CHANGE:

- [x] PHP Backend: Fixes all alters wrongly appearing as fronting.
- [x] AS: Fix the fronting history and status. Only the currently active fronter will be highlighted, not all instances of the same alter.

# 0.2.0+0630260842

## CHANGE:

- [x] PHP backend: `/alters` will now include in the json, the same header values that get set. This is to resolve a bug with the WebApp specifically.
- [x] BREAKING: PHP backend: `/fronting` will now no longer expect request body for a full history request. Full history requests now get pulled from the request parameters. This is due to a bug in the WebApp.
  - This change breaks all public previous versions of the app until an update can go live.
- [x] Fix remember me functionality.

# 0.2.0+0629261800

## ADD:

- [x] New endpoint: `/wipe`. This endpoint is designed to erase all user data. It's only intended to ever be called from a Import function, or somewhere that makes it VERY clear that the action is irreversible.
- [x] Begin to add the automated Octocon data migration functions
- [x] New system field: `Pronouns`. This is just a basic plain text field. Migration ID `0020`
- [x] Add new migration for backend: `0018`, which addresses a bug in which the database would only allow one avatar to be posted for a user at a time. This attempts to address that issue, by making both user and image ID unique keys.
- [x] Start implementing the feedback database table (Migration `0021`, `0022`)
- [x] Add status column to the feedback table (`0022`)
- [x] Add a new table for comments on feedback items (`0022`)
- [x] Adds initial fronting table (`0023`)
- [x] Implements the `/fronting` endpoint.
  - [x] GET will retrieve one of two things. If the parameter json parameters `history` is set to TRUE, it will return all fronting history, including current fronters. Otherwise it only returns current fronters.
  - [x] POST will add someone to front.
  - [x] PUT will insert a StartTime and Endtime as specified by the payload. This is primarily to be used by Import functions.
  - [x] DELETE will delete the fronting object.
  - [x] PATCH will remove someone from front, updating only the EndTime value.
- [x] API bindings for the `NetworkInterface` to interact with the `/fronting` endpoint.
- [x] Added a glow effect and additional spacing for active fronters in the primary alters list
- [x] Made it possible to swipe to "dismiss" alters. This will be used instead to set front, or remove from front.
- [x] Implement set front gesture
- [x] Glow settings!
  - [x] Added Pride Flags as color presets
  - [x] REMOVED: Herobrine.
- [x] Add boolean field type
- [x] Website code, due to google sites being a PITA
- [x] Font for website: Unitblock CC0 : https://ggbot.itch.io/unitblock-font
- [x] Button on alter page to copy permanent profile picture link.

## CHANGE:

- [x] Update the text on onboarding phase 0 (Ad opt in request page)
- [x] Agreeing to ads on the Onboarding page will now enable Ads on navigation by default. By default, this is every 4 page changes.
- [x] Fix a bug in the server's SQL tables, where a image binary could potentially be too long to commit to the database.
- [x] Automatically migrate images being saved with `Set URL` to the `/avatar/` endpoint.
- [x] Fixes the anti-cachebusting feature that was preventing image updates on the edit alter page
- [x] Fully fixes the image bug with migration `0019`.
- [x] Alter background color is now pulled from the alter's system color field data.
- [x] Migration system now uses a state system, so it can easily change behavior and page contents.
- [x] Main website is no longer hosted on Google Sites, prototyping is still done using the visual designer on Sites however.
- [x] Completely remove UUID usage. At least for now.
  - This was causing a massive issue with Int64 in DartJS on the web. It could not be easily resolved, so for the moment we've just ripped out all instances of UUID. We may bring back UUID usage, once we find a way to create a web safe UUID.

# 0.1.0+0617260921

## ADD:

- [x] Liquid Glass Shading
  - [x] Not everything will have liquid glass right away. We'll get stuff converted over time.
- [x] API for type correcting decoded Json to reduce chances of weird and strange errors being thrown. (Attempt to fix Error when loading Alter List)
- [x] Date field type
- [x] Ability to upload and clear alter profile images.
- [x] Return the image from the `avatar` database when it does exist. This code did not previously exist.
- [x] Begin to add a onboarding process
- [x] Adds optional Ads to the app with a Opt Out feature, which is the default.
- [x] Links to Privacy Policy, TOS, and Patreon directly on the Sandwich menu
- [x] Toggleable Banner ad on the main page only for now. This is meant to gather some feedback on placement, and the optional nature of the ads.
- [x] Number field type
- [x] Feedback HUB for users to send feedback, bug reports, or feature requests.
  - [x] This feature will have some integration with Patreon or Ko-Fi, where supporters will be able to receive responses from the development team directly, to see the status on their feedback ticket.
- [x] Update the API implementation sheet.
  - [x] We're now going to be planning to have several new endpoints. All existing ones have been marked as verified if they were not already. New endpoints are for the following: `fronting`, `feedback`

## CHANGE:

- [x] Upon request, changed the ListTile in the EditAlter page for revealing the Alter's ID. This is now a small ElevatedButton.
- [x] (BREAKING) Rip out NBT usage from theming
  - [x] Core Issue: Dart2JS does not support Int64 on the web browser. So, as much as NBT would help with compact theme strings, we cannot use it, if we want to have a fully featured Web interface for the app as well.
  - [x] May go back to NBT once the iOS app can be compiled.
- [x] (BREAKING) Rip out NBT from FieldData
- [x] Convert FieldData editors to use a JSON codec, and base/inherited classes for serialization purposes.
- [x] NBT -> Json
  - [x] Internally, if data was previously NBT, it will be reset to defaults. This is anything from FieldData in Alters to the App Settings. Themes will also need to be recreated/exported using the new serializer.
- [x] Fixed the response format for the `/avatar` endpoints, as they were not returning the `reason` entry.
- [x] Fix the DELETE operation on `/avatar` as it was not using the correct Column name when a image did exist.
- [x] Fix a small oversight with `/avatar` `POST` which would result in the Avatar field not ever getting properly updated. This would cause a disconnect with the Edit page, which called the `Alter#makeAvatarURL` method, and supports custom URLs.
- [x] Fixes image constraints, where a image with an alpha'd top or bottom would be cropped.
- [x] Fixes image caching without the use of cachebusting. Saving or updating image data will now flush the cache. When the Login screen loads, it will also flush the caches now.
- [x] Part way through development, around version code 0616261000, we made the decision to remove banner ads, and instead use Interstitial ads, but give the user control over the frequency and trigger settings.
- [x] Update CI/CD scripts to point to AstaraCreations as the org owner for Switchboard.
- [x] Includes AD_ID permission in the manifest file now.

# 0.1.0+0517261258

## ADD:

- [x] Implement the `/alters` endpoint in the app, so we can retrieve the list of alters.
- [x] Handler for `/robots.txt` which returns a static DENY ALL response.
- [x] `/cron` will now prune the audit log based on timestamp. Audit entries are deleted every 24 hours.
- [x] Adding fields DB table. This will be for data fields like `Description`, or `Fav Color`
- [x] CLI utility for downloading octocon avatar images before sunset of servers.
- [x] Inadvisable remember me function.
- [x] Implement `/fields` endpoint, returns all custom fields, and system fields.
- [x] Implement `/field/uuid` endpoint. Allows fetching one field, deleting fields, and creation of fields.
- [x] Implement Edit Field page
- [x] Add settings page and button for changing the current font.
- [x] Helper functions for storing, clearing, and retrieving the custom font.
- [x] New possible TODO item: `/assets` endpoint to store arbitrary files like fonts. Would enable sharing fonts in theme exports.
- [x] API now includes a `S2CLazyResponse` which all packets are going to be derived from. This is to standardize the serialization and deserialization processes. To reduce redundant actions. Also to make creation of new packets easier.

## FIX:

- [x] The `/alters` endpoint was improperly implemented
- [x] Bug in the app that would cause a endless loop (DDOS) once a access token expired or failed to refresh.
- [x] `/alter/{id}`: `PUT`, `DELETE` and `PATCH` methods have been updated to either return a full Alter, or set `data` to null when there is no alter to return.
- [x] Fixes Bug with API server SQL in PUT method.
- [x] To allow for multiple alters, new DB Migration added (0014), which addresses this bug.
- [x] Adjust the app description in `pubspec.yaml`
- [x] The migration was patched before going live for `0015`, The patch is because it would have failed, adding a NOT NULL with no default. We'll just handle for it being null in the alter endpoints.
- [x] Secured the `/user/` endpoint against SQL injection.
- [x] `/user` will now return a `fields` object in the response, containing all the user's fields.
- [x] Simplify development API for Color serialization and deserialization.
- [x] Fix handling of settings to now check for differences against the default settings.
- [x] Most or all pages now use the Bottom attribute of the AppBar to show the page's title and a divider line. This is instead of having those be part of the page itself.
- [x] Updated the version of LibAC. Moved a few helper functions over to the Library codebase as they are generic enough and useful for other projects.
- [x] Alter patch/put endpoints improperly set the binary data for Fields

# 0.1.0+0419262121

## ADD:

- [x] Color preference settings for the Selected bottom navigation bar indicator.
- [x] Color preference for unselected navigator indicator
- [x] Ability to import app settings
- [x] Ability to reset to default theme

## REMOVE:

- [x] Leftover debug code

# 0.1.0+0419261700

## ADD:

- [x] Implemented `/alters` endpoint
- [x] Start implementing the alters management page, post-login screen.
- [x] App settings screen, with customization options.
- [x] App settings export capability
- [x] Ability to preview what the theme would look like

## CHANGE/FIX:

- [x] Fix the SQL format used for queries in `/alters`
- [x] Fix the images in `/images` or `/avatar` so that the Alpha channel is preserved.

# 0.1.0+0419261054

## ADD:

- [x] Implement the Avatars endpoint on backend
- [x] Added the Avatars table to database
- [x] Added a placeholder Avatar image to be returned when not found, or when not yet set.
  - [x] Contributed by The Asterism Theatre

# 0.1.0+0418261248

## ADD:

- [x] Implement account login.
- [x] Added Privacy Policy Page
- [x] Added package for rendering markdown
- [x] Implement API bindings for checking auth, and refreshing.

## CHANGE:

- [x] Cleaned up code in Login Page regarding the Version number display in the DrawerHeader. It will now use a FutureBuilder to avoid possible crashes.

## REMOVE:

- [x] Removed LOGIN from the sandwich menu. (Redundant)

# 0.1.041826+0916

## CHANGE:

- [x] Moved Pages into their own dart code files, and moved those files into a new pages folder.

# All Previous Versions

## Initial Releases

- [x] Got UI Partially implemented
- [x] Got Application Icon created (The artwork is made by The Asterism Theatre (F: Jordan))
- [x] Backend Server networking created
- [x] Established a standard network protocol for communication.
