# Releasing & Notarization (Maintainers)

Guide for signing, notarizing with Apple, and publishing new Nitidel releases to GitHub Releases.

## Publishing an Update

1. Bump the version in [Info.plist](Resources/Info.plist): `CFBundleShortVersionString` (`1.0.0` → `1.0.1` for fixes, `1.1.0` for new features) and `CFBundleVersion` (`+1`).
2. Commit your changes and `git push` to `main`.
3. Run:

```bash
./build.sh --release
```

The script refuses to proceed if there are uncommitted changes, if `main` does not match `origin/main`, if the `v<version>` tag already exists, or if a **Developer ID Application** certificate or notarization credentials are missing. When all checks pass, it compiles in release mode, runs `--selftest`, notarizes and staples Apple's ticket into both `build/Nitidel.app` and `build/Nitidel.dmg`, and creates the `v<version>` GitHub Release with `build/Nitidel.dmg`, `build/Nitidel.zip`, and the commit list since the previous tag.

The published version is displayed in *Acerca de Nitidel* (*About Nitidel*).

## Signing & Notarization (One-Time Setup)

So any Mac can open the app with a double-click without Gatekeeper warnings, Releases are signed with **Developer ID Application** and notarized by Apple. Set this up once on the releasing Mac with an Apple Developer Program account:

1. Create the certificate in *Xcode › Settings › Accounts* › your Apple ID › **Manage Certificates** › **+** › **Developer ID Application** (only the account holder can create it).
2. Create an app-specific password at [account.apple.com](https://account.apple.com) › *Sign-In and Security › App-Specific Passwords*.
3. Store the credentials in your keychain (prompts for the app-specific password):

```bash
xcrun notarytool store-credentials nitidel-notary --apple-id <your Apple ID> --team-id <your Team ID>
```

To test signing and notarization without publishing a GitHub Release, run:

```bash
./build.sh --notarize
```

> **Note:** Switching from a local signature (*Apple Development* or ad hoc) to *Developer ID* changes the app's code-signing identity, so macOS will prompt once more for Screen Recording and Accessibility permissions.
