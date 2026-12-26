# How Honbako is put together

Honbako is a Swift app for iOS and iPadOS 18 and later. It runs on Apple silicon
Macs as the iPad app. This page says what each part is for and where it is.

| Folder | What is in it |
| --- | --- |
| `Packages/HonbakoKit` | The source interface: what a source is and what it answers |
| `Honbako/App` | Launch, scenes, navigation, shared views, translations |
| `Honbako/Core` | Everything without a screen: sources, database, downloads, backup, sync, MCP |
| `Honbako/Features` | The screens: library, search, reader, settings, ads |
| `HonbakoWidgets` | Home Screen widgets |
| `HonbakoTests` | The app's tests |
| `experiments/extension-runtime`, `Tools/java-extensions` | The Java side of the extension runtime, and how it is built |

## Source interface

HonbakoKit has no dependencies and knows nothing about the app. It has:

- **The data**: a series (`Manga`), a `Chapter`, a `Page`, and the filters, lists
  and settings a source can offer. Some of these are saved as JSON in backups and
  the download queue, so their field names are a file format. Don't rename them.
- **The provider** (`SourceProvider`): the protocol a connector implements. Three
  things are required: search, describe a series and its chapters, and list a
  chapter's pages. Everything else is optional: lists, filters, settings, signing
  in, and how a picture is asked for.
- **The source** (`Source`): a name, languages, addresses and rating around a
  provider. It stamps what the provider returns with its own key, so a book always
  knows where it came from.

Screens never talk to a server or an extension directly. They ask a `Source`.

## Connectors

In `Honbako/Core/Sources`. Each implements the provider for one kind of place.

| Connector | Reads from |
| --- | --- |
| `Files` | Comic archives and EPUB files kept in the app's documents |
| `Servers/Komga`, `Servers/Kavita` | Your own server, through its web API |
| `Servers/Suwayomi` | Your own server, and the sources installed on it |
| `BuiltIn/Java` | Extensions, below |

`SourceList` works out from what is saved which sources there should be, opens them
and tells the screens. A connector to a server describes each question as a `ServerCall`
and reads the answer as `JSON`. Komga, Kavita and Suwayomi can also keep reading
progress on the server (`Honbako/Core/Places`).

## Extension runtime

Builds with `HONBAKO_JAVA_EXTENSIONS` run Java extensions that a reader adds.
Honbako comes with none and names none. A clean clone has this off, and then none
of the code is built.

1. `JavaExtensionRuntime` starts one Java virtual machine inside the app: Eclipse
   OpenJ9, interpreter only, with the OpenJDK 21 class library.
2. `ExtensionBridge.java` loads an extension and turns its answers into JSON.
   Android packages are converted first.
3. `JavaExtensionRunner` implements the provider with those answers.
4. `HonbakoExtensionGate` lets one request in at a time, the most urgent first.
5. Pictures are downloaded by the app, not by Java, unless the extension has to
   unscramble them.
6. `JavaExtensionUpdates` asks the reader's own repositories for newer versions
   once a day. It tells the reader, and installs nothing until they ask.

Java here has no graphics, script engine or browser, so an extension that reworks
a picture, works out a site's script or reads a site that only works in a page
asks the app (`JavaExtensionHost`), which answers with ImageIO, JavaScriptCore
and WebKit. A script gets the language alone: no page, network or files. A page
is seen by nobody, keeps nothing, blocks the usual checks for people, and is
gone when the request ends ([its limits](EXTENSION_LIMITS.md)).

### Its limits

- A request has 90 seconds. Converting a package has five minutes.
- No starting processes, no listening for connections, and no reaching this device
  or the local network.
- While extension code runs, it can read only the runtime, its own file and folder
  and the temporary folder, and write only the last two.
- No loading more code and no native libraries.
- Each installed file is checked against its hash before it runs.

These limits reduce the harm from mistakes and simple abuse. They don't stop code
written to defeat them. Java's security manager is deprecated, and reflection can get
around it. The iOS sandbox is the boundary that holds. An extension may contact
any public site that isn't blocked, and a thread that never ends can't be stopped
until the app restarts. [EXTENSION_LIMITS.md](EXTENSION_LIMITS.md) has the full
list and says what has and hasn't been tested.

## Reader

Three parts, each of which can be tested without the others:

- **The session** (`ReadingSession`) knows what is being read: the chapter and the
  ones around it (`ChapterRun`), the pages in view, and what of that has been
  written down. It has no views. Writes happen one after another, in the order
  things happened.
- **The screen** (`PageScreen`) shows pages. There is one for each way of reading. A
  screen is told where to go, and says what happened on it: pages are listed, a
  page is in view, the reader wants the next chapter. It saves nothing.
- **The shell** (`ReaderViewController`) has the controls, and passes what one says on
  to the other.

`ChapterPages` lists a chapter's pages and `PageContentLoader` gets what is on one,
for every screen alike. The screens:

- **Paged.** `ReaderPagedGraph` decides which pages stand together in a spread, and
  how the chapters before and after join on. `ReaderBookPlan` maps that onto the
  two sides of real sheets of paper. The turn is a sheet of triangles drawn with
  Metal (`HonbakoPageCurlMetalRenderer`), moved by springs that are solved exactly,
  so they look the same at any frame rate (`HonbakoPageCurlDynamics`).
- **Scrolling**, for webtoons. The strip is up to three chapters long (`Strip`).
  `StripPlan` works out where each page lies and which to keep still while pages
  above it change height, with nothing but numbers. The cells are made with Texture.
- **Text**, paged or scrolling. `Typesetter` sets Markdown in type and `SheetCutter`
  cuts it into pages that end on a whole line, never on a heading.

**Panel by Panel** (`PanelFlow`) finds panels without a trained model: it floods in
from the paper at the page's edge and cuts what is left along the gutters.

Pictures go through Nuke. Steps that trim margins or resize are in
`Honbako/Features/Reader/Processing`.

## Storage and sync

- **Database.** Core Data, in `Honbako/Core/Database`, with two stores: one that
  can be mirrored to the reader's private iCloud database, and one that stays on
  the device. The store is opened away from the main thread.
- **Rows** (`Rows`) are the database's own. Screens get values that are read from
  them away from the main thread, such as `StoredBook`.
- **Writes take turns.** Nothing in the store itself forbids two rows for one book.
  Anything that may add or remove rows goes through `SeriesWriteQueue`, so two
  writers can't both decide a book is missing.
- **Secrets** are in the Keychain (`HonbakoSecrets`), never in settings. They are
  not synced through iCloud Keychain.
- **Downloads** are files on the device (`Honbako/Core/Offline`).
- **Backups** are one file a day (`Honbako/Core/Copies`), without passwords.
  Opening one puts it back, all of it or nothing. Files from earlier versions
  still open, and have to go on opening.
- **Widgets** run apart from the app and get only what they show, through
  `HonbakoWidgetSnapshot`.

## MCP

`Honbako/Core/Automation` lets an AI app the reader chooses work with the library.
In local mode the phone hosts the server, on the same Wi-Fi, only while Honbako is
open. The remote mode uses a server run by Honbako, which isn't in this repository.

## Build variants

`Honbako/Honbako.xcconfig` holds the switches. All are off in a clean clone.

| Switch | What it adds |
| --- | --- |
| `HONBAKO_EXTERNAL_SOURCES` | Connections to sources that aren't your own server |
| `HONBAKO_JAVA_EXTENSIONS` | The extension runtime. Needs a Java engine you [build once](BUILD_EXTENSIONS.md), and a device |
| `HONBAKO_ADS` | Ads at chapter ends for readers without Pro |

## Tests

- `Packages/HonbakoKit/Tests` runs on the Mac in seconds, without a simulator.
- `HonbakoTests` runs in the simulator. Servers are stand-ins with recorded
  answers, in `Fixtures`. Files named `…ContractTests` describe what a part must
  do, whatever is inside it.
- `HonbakoStoreKitTests` is a scheme that runs the purchase tests against Apple's
  local store.
- `experiments/extension-runtime/sandbox_tests` tries each thing an extension must not
  do, in Java on a Mac.

On GitHub, `scripts/ci/test_shards.py` splits the app's tests into four parts. The
last part runs whatever the others don't, so a new test can't be missed.
