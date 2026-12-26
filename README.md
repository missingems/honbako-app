# Honbako

A manga reader for iPhone, iPad and Mac. Books open, and their pages turn, like
paper.

- **Your own books.** Read comic archives and EPUB files from the device, or
  connect your own Komga, Kavita or Suwayomi server.
- **A page that behaves like one.** Paged reading with a real page curl and
  two-page spreads, a scrolling reader for webtoons, a text reader, and Panel by
  Panel, which finds the panels on the device.
- **Your place, kept.** Library, history and downloads, with iCloud sync, backups
  and Home Screen widgets.
- **Open to your tools.** An optional MCP server lets an AI app you choose see
  your library.

Honbako needs iOS or iPadOS 18, and runs on Macs with Apple silicon. The interface is in
English, Japanese, French, Simplified Chinese and Traditional Chinese.

The app is on the App Store. Help and contact:
[honbako.xyz](https://honbako.xyz) and jun@honbako.xyz.

Honbako comes with no books and no list of places to get them. It gives nobody
the right to read or copy a work: that is up to the work's owner and your law.

## Build it

You need a Mac with **Xcode 27.1** or later.

1. Clone the repository and open `Honbako.xcodeproj`.
2. Choose the **Honbako** scheme and an iPhone simulator.
3. Run.

Xcode fetches the packages. Nothing private is needed for the simulator.

To run it on your own iPhone, choose your team and your own bundle ID under
**Signing & Capabilities** for the app and the widgets. iCloud, notifications and
widgets need capabilities that a free Apple account may not offer.

Honbako's own accounts are not in this repository. Without them, ads are Google's
test ads and purchases go straight through StoreKit. To use yours, put the values
named in `Honbako/Accounts.xcconfig` into a file beside it called
`LocalAccounts.xcconfig`, which git leaves out.

A clean clone builds with these parts off:

| Part | Switch | What it needs |
| --- | --- | --- |
| Extensions that run on the device | `HONBAKO_JAVA_EXTENSIONS` | A runtime you build yourself: see `Tools/java-extensions/prepare.sh`. Devices only |
| Ads at chapter ends | `HONBAKO_ADS` | Nothing, but Google's libraries are linked either way |

Some pictures here are plain stand-ins for artwork that isn't ours to give away.

## Test it

The source package, in a few seconds:

```bash
swift test --package-path Packages/HonbakoKit
```

The app, in Xcode with **Product → Test**, or:

```bash
xcodebuild test -project Honbako.xcodeproj -scheme Honbako -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Three tests need the licensed artwork and fail without it. They are listed in
[scripts/ci/skipped-tests.txt](scripts/ci/skipped-tests.txt), and the automatic
tests leave them out. Purchases are tested with the **HonbakoStoreKitTests**
scheme.

Every pull request is tested on GitHub, with the app's tests split over several
machines, and checked for unlisted licences and for secrets.

## How it is put together

```
Reader and screens  ──▶  Library, downloads, backup  ──▶  Database, files, iCloud
        │
        ▼
Source interface (HonbakoKit)
        │
        ├── Connectors: files on the device, Komga, Kavita, Suwayomi
        └── Extensions: a Java runtime with limits, in builds that include it
```

- **HonbakoKit** is a small Swift package that says what a source is. The app
  asks every source the same few questions, whatever is behind it.
- **Connectors** answer those questions for files and servers.
- **The extension runtime** lets a device build run Java extensions that a reader
  adds. Honbako comes with none and names none. It limits their files, network,
  time and code, but it is a second line of defence. The iOS sandbox is the one
  that holds.
- **The reader** keeps what is being read apart from how it is shown, so the paged,
  scrolling and text readers share one session.
- **Storage** is Core Data, with an iCloud store and one that stays on the
  device. Passwords are in the Keychain.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) goes into each part.

## Credit

Honbako began as a fork of [Aidoku](https://github.com/Aidoku/Aidoku), the iOS
manga reader by [Skittyblock](https://github.com/Skittyblock), and could not have
started without it. Thank you to Skittyblock and everyone who has worked on
Aidoku. Honbako is a separate project, and Aidoku's authors aren't responsible
for it.

Versions 1.0.0 to 1.0.2 contained Aidoku code and did not credit it. That was a
mistake. Their source is available under the same licence to anyone who asks:
write to jun@honbako.xyz.

The code has since been rewritten, and the way the sources, the library and the
reader work has been designed anew. The version this repository starts from was
compared with Aidoku at commit `ceee58b` (17 October 2026) and its source runner at
`dc53eb5` (11 October 2026), leaving out spaces, comments and imports and treating
the two apps' names as the same:

- No source code file is identical. The identical files are the licence text and
  six short ones that Xcode writes.
- 324 of about 114,000 lines of Swift, or 0.3%, sit in runs of three or more that
  also appear in Aidoku and are at least 45 characters long. They are common
  ways to call Apple's frameworks and short declarations. No such run is six
  lines or longer, and none is shared with the source runner.
- Counting shorter runs too, which are closing brackets and other very short lines,
  it is 3,909 lines, or 3%.
- No text key is shared, apart from one that Apple defines. Between 86 and 109
  texts in each language are the same, all of them short labels.

Some names are the same because they have to be. The fields of the database and
of backups keep theirs, so that a library from an earlier version still opens.

Honbako's own code is written by Jun. The other projects it is built with are in
[NOTICE](NOTICE).

## Licence

Honbako is free software under the
[GNU General Public License, version 3](LICENSE).

It is copyleft. You may use, study, change and share it, and sell copies of it. If
you give anyone a copy, changed or not, you have to:

- pass it on under the same licence, with the same freedoms;
- give them the complete source of the version they got, or say where it is;
- keep the copyright and licence notices, and say what you changed and when.

There is no warranty. The [licence](LICENSE) itself is what counts, not this summary.

Jun gives [two additional permissions](ADDITIONAL-PERMISSION.md) for the code
they own: it may be combined with Google's advertising libraries, which are not
free software, and it may be distributed through the App Store and TestFlight.
They don't cover code written by anyone else.

The name Honbako, the icon and the artwork are not part of the licence. If you
publish your own version, please give it its own.

To take part, read [CONTRIBUTING.md](CONTRIBUTING.md).
