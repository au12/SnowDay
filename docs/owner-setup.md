# What only the repository owner can do

A chat can't create secrets, App Store Connect records or TestFlight groups. These are the steps, in order.
Steps 1 to 3 are needed before the first TestFlight build; step 5 is optional.

## 1. Repository secrets

The same four values your other apps use. In a terminal where `gh` is signed in:

```sh
gh secret set APPLE_TEAM_ID        -R au12/SnowDay   # paste your 10-character Team ID
gh secret set APPLE_API_KEY_ID     -R au12/SnowDay   # the App Store Connect API key's ID
gh secret set APPLE_API_ISSUER_ID  -R au12/SnowDay   # the issuer ID (a UUID)
base64 -i ~/Downloads/AuthKey_XXXXXXXXXX.p8 | gh secret set APPLE_API_KEY_P8 -R au12/SnowDay
```

The API key needs the **Admin** role; with any other, signing fails with "Cloud signing permission error". If the
`.p8` file is gone, make a new key: App Store Connect, Users and Access, Integrations, App Store Connect API, +.
It can be downloaded only once.

## 2. The app record

The bundle ID is `com.au12.snowday`. It is permanent once the record exists.

1. [developer.apple.com/account](https://developer.apple.com/account), Certificates, IDs & Profiles, Identifiers, +.
   App IDs, App. Description `Snow Day`, Bundle ID **Explicit** `com.au12.snowday`. No capabilities. Register.
2. [appstoreconnect.apple.com](https://appstoreconnect.apple.com), Apps, +, New App.
   - Platform: **tvOS**
   - Name: `Snow Day Arcade`. Plain "Snow Day" is taken by a weather app and App Store Connect refuses
     duplicates. This name only shows in TestFlight; the Apple TV's home screen says Snow Day.
   - Primary language: English (U.S.). Bundle ID: `com.au12.snowday`. SKU: `snowday`. User Access: Full Access.

## 3. TestFlight on the Apple TV

1. In the app record: TestFlight, Internal Testing, +. Name the group `Home`, turn on automatic distribution, and
   add yourself.
2. On the Apple TV: install **TestFlight** from the App Store and sign in with the same Apple ID.
3. Start a build: GitHub, Actions, **Apple TV app**, Run workflow. About 5 to 15 minutes after it finishes, Snow Day
   appears in TestFlight on the Apple TV.
4. The first build asks an export-compliance question. Snow Day uses encryption only to sign in to your own server
   over SMB; answer for your situation.

Builds expire after 90 days. The workflow rebuilds and uploads on the 3rd of each month.

## 4. On the server

- **A user name and password.** Guest sign-in doesn't work with current SMB servers (see
  [troubleshooting](troubleshooting.md)). On Unraid: Users, Add User, then give that user access to the share
  under Shares, SMB Security Settings.
- **Write access for saves.** Snow Day keeps everything in a folder called `Snow Day` at the top of the folder you
  pick. If the games share is read-only, setup asks for a second place.
- **PlayStation BIOS.** Copy `scph5501.bin` from your own console into `Snow Day/bios`. The app checks it and says
  so in plain words if it is missing or the wrong file.
- **Folders.** Console folders such as `NES`, `SNES`, `GBA`, `N64`, `PSX` and `GameCube` let Snow Day sort `.zip`,
  `.iso` and `.chd` files without opening them.

## 5. Registering the Apple TV (optional for now)

TestFlight doesn't need this, because the app is signed at export with Apple's cloud certificate. It is needed to
run the app from Xcode, and later for the Top Shelf extension.

1. Apple TV: Settings, Remotes and Devices, Remote App and Devices. Leave that screen open.
2. Mac, same network: Xcode, Window, Devices and Simulators. The Apple TV appears; click Pair and type the code
   from the TV.
3. Select it and copy its Identifier. At developer.apple.com: Devices, +, Platform tvOS, paste the identifier.

## 6. Sending back a report

After playing, the share holds:

- `Snow Day/reports/speed-report.txt`: the speed test, one line per game
- `Snow Day/logs/snowday.log`: what the app did, including emulator messages

Send either file as it is.
