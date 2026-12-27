# Honbako

A manga and comic reader for iPhone, iPad and Mac.

**[Download Honbako on the App Store](https://apps.apple.com/app/id6827059668)**, free.

- Opens CBZ, ZIP and EPUB files, and Komga, Kavita and Suwayomi servers
- Paged, scrolling and text readers, two-page spreads, and panel-by-panel view
- Library, reading history and downloads
- iCloud sync, backups and widgets
- Optional MCP server, so AI apps can connect to your library

Requires iOS or iPadOS 18, or a Mac with Apple silicon. Available in English,
Japanese, French, Simplified Chinese and Traditional Chinese.

Website: [honbako.xyz](https://honbako.xyz). Contact:
jun@honbako.xyz.

Honbako does not include or link to any content. You are responsible for having
the right to read what you add.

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
| Extensions that run on the device | `HONBAKO_JAVA_EXTENSIONS` | A Java engine you build once: [the steps](docs/BUILD_EXTENSIONS.md). A real device, not the simulator |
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

```mermaid
flowchart TD
    screens["Screens<br/>library, search, settings"] --> kit
    reader["Reader<br/>paged, scrolling, text"] --> kit
    screens --> library
    reader --> library
    library["Library, history, downloads, backups"] --> kit
    library --> store[("Core Data and files")]
    store <-.-> icloud(["iCloud"])
    store --> widgets["Widgets"]
    ai(["AI app"]) <-.-> mcp["MCP server"]
    mcp --> library

    kit{{"HonbakoKit<br/>one interface for every source"}}
    kit --> files["Files<br/>CBZ, ZIP, EPUB"]
    kit --> servers["Servers<br/>Komga, Kavita, Suwayomi"]
    kit --> runner["Extension runner"]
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

### The extension runner

Extensions are Java programs. iOS has no Java, so Honbako carries its own: Eclipse
OpenJ9, running inside the app as an interpreter.

```mermaid
flowchart TB
    kit{{"HonbakoKit"}} --> runner["JavaExtensionRunner · Swift<br/>turns a question into JSON"]
    runner --> gate["HonbakoExtensionGate · Swift<br/>one at a time, most urgent first"]
    gate --> executor["HBJavaExtensionExecutor · Objective-C++<br/>starts Java and calls it"]
    executor <-->|"JSON"| bridge["ExtensionBridge · Java<br/>loads the extension"]
    bridge <--> limits["ExtensionSandbox · Java<br/>limits files, network and time"]
    limits <--> extension(["The reader's extension"])
    extension <--> site(["Website"])
    bridge <-.-> host["JavaExtensionHost · Swift<br/>pictures from ImageIO<br/>scripts from JavaScriptCore"]
```

A search goes from HonbakoKit down to the extension, and the answer comes back up as
JSON. The app then downloads the pictures itself, unless the extension has to unscramble them. Java has no graphics
or script engine here, so it asks the app for those.

An extension that arrives as an Android package is converted to a JAR once, when it
is installed, and checked against its hash each time it is loaded.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) goes into each part.

## Your data

There is no Honbako account. Your library, history, downloads and settings are on
your device. Nothing is used to track you across other apps or websites.

Some features send data elsewhere:

| Feature | What leaves the device | Where it goes |
| --- | --- | --- |
| Your own server | Searches, what you open, your sign-in | That server |
| Extensions, if you add any | Searches, what you open, your IP address | The extension's website |
| iCloud sync, off until you turn it on | Library, history, sources and a device name. No passwords or downloads | Your private iCloud |
| Purchases | App Store purchase records, an anonymous ID, app and device details | Apple and RevenueCat |
| Ads, without Pro | IP address, an ID for this app, device details, and the ads seen or tapped | Google |
| Remote MCP, off until you turn it on | See below | Honbako's server and the AI app you connect |

**Linked to you.** Remote MCP keeps one workspace for each Apple Account, found by a
hashed identifier from the App Store, so what it stores is linked to that account.
Purchases are tied to an anonymous ID, not to a name or an email address.

### MCP

MCP lets an AI app work with your library. It is off by default, and you choose what
the AI may do when you connect.

- **On your network.** The AI app talks straight to your device with a key, over the
  same Wi-Fi, only while Honbako is open. Nothing goes through Honbako's server.
- **Remote.** Honbako's server stores the library titles you share, your reading
  position, and requests and their results, which can include searches and reading
  history. If you allow page access, it also stores the page you are on once the AI
  asks to see it. Turning MCP off while online deletes what that device shared.
  Disconnecting all devices deletes the workspace. Small hashed records stay, so that
  only your own devices can connect to it again.

What the AI app receives is handled under its own provider's privacy policy.

### Ads

Without Pro, an ad from Google AdMob can appear between chapters: at most one every
three chapters, and never two within five minutes. Pro removes them.

- Honbako asks only for ads that are not personalised and suit a general audience.
- It never gives Google your library, your history or the titles you read.
- Where the law requires it, it asks for consent first.

The [privacy policy](https://honbako.xyz/privacy) has the full details.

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
