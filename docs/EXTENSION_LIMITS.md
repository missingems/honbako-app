# Limits on extension code that runs on the device

Extensions are third-party programs. When they run inside the app (builds with
the Java runtime) they run with these limits.

The code is `experiments/extension-runtime/java/com/missingems/honbako/runtime/ExtensionSandbox.java`
and `ExtensionBridge.java`. `HBJavaExtensionExecutor.mm` turns the limits on
when it starts the runtime (`-Dhonbako.sandbox=enforce`,
`-Djava.security.manager=allow`).

## What is limited

| Limit | Rule |
| --- | --- |
| Time | A request gets 90 seconds (5 minutes to turn an APK into a JAR). After that the app gets a timeout and shows "This Is Taking Too Long". |
| Processes | Starting one is refused, for all code in the runtime. So is exiting or halting it. |
| Network | No connection to this device, the local network, link-local or other non-public addresses, checked on the address a name resolves to. No connection to a site on Honbako's blocklist, including by redirect. No listening sockets. |
| Files | While extension code is running: read only the Java runtime, the bridge's own JARs, the extension's own JAR, its data folder and the temporary folder; write only the last two. Each extension's data folder is `Application Support/JavaExtensions/ExtensionData/<package>`, removed with the extension. |
| Code | An extension can't create a class loader or load a native library, and isn't handed `ProcessBuilder`, `URLClassLoader`, `sun.misc.Unsafe`, `javax.script`, `java.lang.foreign`, JDK internals or the bridge's own classes by name. It can't call the bridge. |
| Settings | An extension can't replace the security manager or change `java.*`, `jdk.*`, `sun.*`, `user.*`, `javax.net.*` or `honbako.*` system properties. |

If the security manager can't be installed, the bridge refuses to run any
extension (`errorType: sandboxUnavailable`) rather than run them unlimited.
That is a choice: on a runtime where `-Djava.security.manager=allow` doesn't
work, on-device extensions stop working until it is fixed. There is no
fallback: extensions run on the device or not at all.

## What the app does for extensions

Java on the device has no web view, JavaScript engine or graphics, so the
bridge asks the app (`AppHost.java`, answered by `JavaExtensionHost.swift`).
Nothing else can be asked, and extension code can't reach `AppHost` by name.

| What | How it is held |
| --- | --- |
| Web pages (`AppWebView.java`, `JavaExtensionWebPage.swift`) | WebKit, in a page nobody sees. It starts empty: no cookies or storage of the app's or of another extension's, only the cookies this extension already has for the site, and those it gets go back to it. `http` and `https` only, not this device, the local network or a blocklisted site, for the page and everything in it. Closed when the request ends; at most eight pages and scripts open at once. |
| Scripts (`AppScript.java`, `JavaExtensionScript.swift`) | JavaScriptCore with the language alone: no page, network or files. A minute for each script. One that runs on can't be stopped; after two of those no more are started until the app is. |
| Pictures (`Pictures.java`) | ImageIO, up to 20 million pixels. Boxes and lines of text can be drawn into one, with a font the extension brings; text isn't broken into lines. |

**A site's check for people is the reader's to answer.** Some extensions load
the check (Cloudflare Turnstile and the like) in a hidden page and hope it
passes. Hidden pages refuse to load those checks, the request ends as a
Cloudflare check does, and the app shows the reader the site
(`HonbakoCloudflareCheck`).

iOS doesn't let an app answer a page's own requests. `shouldInterceptRequest`
hears of requests made by scripts, and what it returns is ignored.

A page picture whose address has a note after `#` is fetched by the extension
(`JavaExtensionPicture`), since many sites send pages scrambled. After six in
a row that it leaves unchanged, others with that kind of note come straight
from the site.

## What is not limited

- **Names that lead home.** A hidden web page is held to addresses by name. A
  public name that resolves to an address on the local network is refused for
  the extension's own requests and not for what a page loads. WebKit doesn't
  say where a name leads.

- **Which public sites an extension talks to.** It is not held to the sites it
  declares. Extensions call API, image and login hosts that differ from their
  base address and nothing in a package lists them. The rule is "any public
  host except the blocklist".
- **A thread that never ends.** Java can't stop a thread. The request times
  out, that extension is refused until its thread ends, and after three such
  threads every request is refused until the app is restarted. A thread that
  is spinning keeps using a CPU core until then.
- **Memory.** The runtime's heap is capped (256 MB) for all extensions together.
- **Deliberate attack.** This is defence in depth. The security manager is a
  deprecated Java feature, the runtime carries `sun.misc.Unsafe` for Kotlin and
  Okio, and code written to get past these checks by reflection can. The iOS
  app sandbox is the boundary that holds. Extension code can still read
  whatever another extension put in the shared temporary folder.

- **What an extension calls its books, chapters and pages.** Honbako keeps those
  addresses as text (up to 16 KB, no control characters) and hands them back to
  the same extension; it never fetches them itself, and only opens a web page
  for `http` and `https`. The address of a picture, which Honbako does fetch,
  has to be `http` or `https`, without a sign-in in it. An extension can have
  1,024 sources, each with preferences of its own.

## What this can break

- Extensions for a server on the home network or on the device itself
  (self-hosted libraries at `192.168.x.x`, `10.x.x.x`, `localhost`): refused.
  Honbako's Personal Server support is the way to read from those.
- Extensions that read or write shared storage outside their own folder
  (local-folder sources, downloads to external storage).
- Extensions that load code at run time (a class loader of their own, a
  native library) or evaluate JavaScript through `javax.script`.
- On a host without the app, such as the tests: extensions that need a web
  page or a script.
- Extensions that set a `java.*` or similar system property, or call
  `System.getProperties()`: the call throws `SecurityException`.
- Very slow sites or very large chapter lists that need more than 90 seconds
  in an interpreter.
- A network that answers public names with private addresses (some corporate
  and carrier networks, and VPN apps that hand out addresses from
  `10.0.0.0/8` or `100.64.0.0/10`): every request is refused there. The range
  VPN and proxy apps most often use for this, `198.18.0.0/15`, is let through
  for that reason.

## Tests

    python3 experiments/extension-runtime/sandbox_tests/run.py \
        --java /opt/homebrew/opt/openjdk@21/bin/java \
        --java <openj9 macOS build>/images/jdk/bin/java

Builds the bridge from this checkout and Honbako's own fixture extension
(`sandbox_tests/fixture`), which tries each forbidden thing on request, and
checks 175 outcomes per Java: ordinary work is untouched (nothing refused in a
normal session), what an extension notes on a book or chapter comes back to it,
each limit refuses, refusals don't leave Java or other
extensions unusable, the deadline, and that with the options absent
nothing changes. It uses no third-party extension.

In a debug build, `-Honbako.Extensions.limits report` records what would be
refused without refusing it.

## Runtime modules

`prepare.sh` now links fewer JDK modules (see the note there). That list is
also untested on a device; `--full-modules` links the previous one.
