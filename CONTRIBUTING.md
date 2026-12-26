# Contributing to Honbako

Thank you for helping. Bug reports are as welcome as code.

## Report a problem

Open an issue with what you did, what happened, what you expected, and the
version of Honbako and iOS. Leave out server addresses, passwords and account
names. If the problem could put readers at risk, write to jun@honbako.xyz instead
of opening an issue.

Please don't ask for, or link to, places to get manga or extensions.

## Send a change

1. For anything large, open an issue first so nobody's work is wasted.
2. Keep a pull request to one thing.
3. Add or update a test for what you change. The README says how to run them.
4. Match the code around yours. Wording shown to readers goes in all five
   languages under `Honbako/App/Resources/Localization`. Say so if you can't
   translate it.
5. Wait for **All tests** and **Licences and secrets** to pass.

## Licence of your contribution

By sending a contribution you confirm that:

- you wrote it, or have the right to give it under these terms;
- it is licensed under the GNU General Public License, version 3; and
- you also give the two additional permissions in
  [ADDITIONAL-PERMISSION.md](ADDITIONAL-PERMISSION.md) for it, which allow it to
  be combined with Google's advertising libraries and distributed through the App
  Store and TestFlight.

You keep the copyright to your work. Put this line in the pull request, with your
name or the name you go by:

    I agree to the licence terms in CONTRIBUTING.md. <name>

Without the additional permissions a change can't be merged, because the App
Store version couldn't contain it.

Don't copy code from another project, even a GPL one, without saying so in the
pull request. Its authors haven't given those permissions, so it usually can't be
used here.

## Adding a dependency

Read its licence. It has to be compatible with GPLv3. Then add it to:

- `scripts/checks/licences.json`
- `NOTICE`
- `THIRD-PARTY-LICENSES.txt`

The checks fail until the first two are done. Pictures, fonts and sample pages
need a licence that lets everyone pass them on.
