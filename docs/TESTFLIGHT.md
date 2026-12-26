# Sending a build to TestFlight

The **TestFlight** workflow archives the app, looks the archive over, uploads it
and gives it to the internal testers. It runs only when someone with write access
starts it, on the main branch of the original repository, and only on a commit
whose **All tests** and **Licences and secrets** checks have passed. Pull requests
and forks can't start it and never see its secrets.

With **Send it to TestFlight** left off, it does everything but the upload. Use
that to try the pipeline.

The logs of a public repository are public, so Xcode's output stays in a file on
the machine and only its errors are shown, without the team or the certificate.

## What comes from where

The app is built from this repository. Three things can't be in it, and come from
a private repository that the workflow reads with a key for that alone:

- the pictures under a licence that doesn't let everyone pass them on;
- the compiled Java runtime that extensions run on, with its headers;
- the libraries extensions use, as a JAR.

The runtime and the libraries are other projects' open-source software. `NOTICE`
says where their source is, and the exact versions and patches are in the app under
**Settings → Open-Source Licenses**. The extension bridge, which is Honbako's own,
is built from this repository each time.

The private repository holds `pictures/` (with the paths they have here),
`runtime/` (`bundle/`, `include/` and `prelinked/libopenj9.a`, as
`Tools/java-extensions/prepare.sh` makes them) and `SHA256SUMS`.

## Set it up once

1. **Settings → Environments → New environment**, named `testflight`. Under
   **Required reviewers** add yourself, and under **Deployment branches and tags**
   allow only `main`.

2. **Secrets and variables → Actions → Variables**, three of them:

   | Variable | What goes in it |
   | --- | --- |
   | `APP_BUNDLE_ID` | The app's bundle ID |
   | `BUILD_PARTS_REPOSITORY` | The private repository, as `OWNER/NAME` |
   | `TESTFLIGHT_REPOSITORY_ID` | The number from `gh api repos/OWNER/NAME --jq .id` |

3. **A key for App Store Connect.** At
   [App Store Connect](https://appstoreconnect.apple.com) open **Users and
   Access → Integrations → App Store Connect API → Team Keys** and make a new key
   for this alone, with the **Admin** role. Signing in the cloud needs that role.
   Download the `.p8` file: Apple offers it once.

4. **A development certificate.** In Keychain Access, under **My Certificates**,
   find **Apple Development**, export it as a `.p12` file and give it a password.
   If there is none, Xcode makes one in **Settings → Accounts → Manage
   Certificates**.

5. **The secrets.** This asks for each one and puts it in the environment. Nothing
   is printed or kept:

   ```bash
   scripts/ci/set_testflight_secrets.sh OWNER/NAME
   ```

   | Secret | What goes in it |
   | --- | --- |
   | `ASC_KEY_ID`, `ASC_ISSUER_ID` | Shown beside and above the key |
   | `ASC_KEY_P8` | The text of the `.p8` file |
   | `APPLE_DEVELOPMENT_P12_BASE64` | The `.p12` file |
   | `APPLE_DEVELOPMENT_P12_PASSWORD` | Its password |
   | `APPLE_TEAM_ID` | The Apple developer team that owns the app |
   | `TESTFLIGHT_GROUP` | The internal testers' group, exactly as named in App Store Connect |
   | `LOCAL_ACCOUNTS` | The text of `Honbako/LocalAccounts.xcconfig` |
   | `BUILD_PARTS_KEY` | A new read-only key for the private repository, made by the script |

6. Delete the `.p8` and `.p12` files from the Mac, or keep them in a password
   manager.

## Send a build

**Actions → TestFlight → Run workflow.** Type the version the project has and a
build number higher than any used before, choose whether to send it, then approve
the run when GitHub asks. A build that was sent ends green only when Apple reports
it as in testing.

The build is marked for internal testing, so it can't go to the App Store by
mistake. Tag the commit of every build that reaches anyone, so its source can be
found.
