# Build Honbako with extensions

A clean clone has extensions switched off, in Debug and in Release. They are Java
programs, iOS has no Java, and the Java engine Honbako runs them on is too big to
keep here. You build the engine once, on your Mac, and then every device build of
your clone has extensions.

They work on a real iPhone or iPad only. In the simulator the app builds without
them.

## What you need

- A Mac with Apple silicon and Xcode 27.1.
- [Homebrew](https://brew.sh).
- About 15 GB of free space, and about an hour. Most of it is waiting.
- An iPhone or iPad, and an Apple account to sign with.

Use folders with no space in their names.

## 1. Get the tools

```bash
brew install openjdk cmake autoconf
```

## 2. Build the Java engine

The engine is Eclipse OpenJ9 with the OpenJDK 21 library. The scripts that build it
for iOS come from another open-source project, oneechan-runtime.

```bash
git clone https://github.com/leros1337/oneechan-runtime.git ~/oneechan-runtime
cd ~/oneechan-runtime
git checkout b67f945a00c649251f18f808e693f05da469a112
cd jvm-ios
./fetch-openj9.sh
./build-openj9-macos.sh
./build-openj9-ios.sh iphoneos
```

The Mac build is needed too: it packs the library for the iPhone one.

## 3. Get the libraries extensions use

Extensions expect a set of Android and Kotlin libraries. They are taken out of the
Suwayomi-Server JAR. Get exactly this version, and check it:

```bash
curl -fL -o ~/Suwayomi-Server.jar https://github.com/Suwayomi/Suwayomi-Server/releases/download/v2.4.2366/Suwayomi-Server-v2.4.2366.jar
shasum -a 256 ~/Suwayomi-Server.jar
```

It should say `af9feb20af9d7ebe9e30769e6c6ebc7fc7ab1c447388d42e0280b1da5fe07bfd`.

## 4. Put them together

In your clone of Honbako:

```bash
sh Tools/java-extensions/prepare.sh \
    --openj9 ~/oneechan-runtime/jvm-ios \
    --suwayomi ~/Suwayomi-Server.jar \
    --jdk "$(brew --prefix openjdk)"
```

It ends with `Java runtime ready`. The result goes to
`~/Library/Developer/HonbakoJavaRuntime`. The script also writes
`Honbako/LocalJavaExtensions.xcconfig`, which switches extensions on for this clone
and which git leaves out.

## 5. Run it

1. Open `Honbako.xcodeproj` again, so that Xcode reads the new settings.
2. Choose your team and your own bundle ID for the app and the widgets.
3. Choose your iPhone, not a simulator, and run.

**Extensions** is now under the Import button in Library, and in Settings.

## If it isn't there

- You ran it in the simulator.
- `Honbako/LocalJavaExtensions.xcconfig` isn't in the clone you are building. Step 4
  writes it into the clone it runs in.
- Xcode kept an old build. Choose **Product → Clean Build Folder** and run again.

## Later

After you change the Java code in `experiments/extension-runtime/java`:

```bash
sh Tools/java-extensions/prepare.sh --bridge-only --jdk "$(brew --prefix openjdk)"
```

To switch extensions off again:

```bash
sh Tools/java-extensions/prepare.sh --off
```

If you give your build to other people, its licences ask you to offer the source of
what is in it. `NOTICE` lists the parts.
