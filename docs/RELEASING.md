# Releases

Every merge to `main` that touches what ships publishes a new [GitHub Release](https://github.com/thatnaveenguy/skyslip/releases) with the app attached. Nothing is done by hand: no tags to push, no version to edit.

## What happens on a merge

`.github/workflows/release.yml` runs on each push to `main` that touches what ships (listed below):

1. Works out the next version (`scripts/next-version.sh`), and checks `WHATS_NEW.md` has its notes under that version (see below).
2. Checks the version and notes scripts (`scripts/check-scripts.sh`) and runs the tests (`swift test`).
3. Builds the universal app (`UNIVERSAL=1 scripts/bundle.sh`) with that version stamped into its `Info.plist`. The build number (`CFBundleVersion`) is the workflow's run number.
4. Signs and notarizes it, if the signing secrets are set (see below).
5. Packs it two ways: a disk image (`scripts/dmg.sh`) that people open and drag onto the Applications link inside, and a zip. The disk image is mounted and the app inside checked before it ships. With the signing secrets set, the disk image is signed and notarized too.
6. Writes `install.sh`, the Terminal install (`scripts/install-script.sh`, see below), and signs the zip for updates and writes `appcast.xml` (`scripts/appcast.sh`), if the updates key is set (see below). `scripts/check-release-files.sh` checks both.
7. Creates the tag `vX.Y.Z` and a release with `SkySlip-X.Y.Z.dmg`, `SkySlip-X.Y.Z.zip`, a `.sha256` checksum for each, `install.sh` and `appcast.xml`. Its notes start with the version's lines from `WHATS_NEW.md`.

If any step fails, nothing is published, and people keep the last release. Fix it on `dev` and merge again. If GitHub never found a macOS runner ("The job was not acquired by Runner"), re-run the job.

Only pushes that touch what ships (`Sources/`, `Support/`, `Package.swift`, `Package.resolved`, `WHATS_NEW.md`, or the packaging scripts in `scripts/`) trigger a release. Changes limited to docs, tests, skills, dev scripts or workflows do not release. To release `main` anyway, run the **Release** workflow by hand from the Actions tab.

Releases run one at a time. If two merges land close together, the second waits for the first.

Pull requests don't run any of this, whichever branch they're for: GitHub's macOS runners are scarce, so a merge to `main` is the first time GitHub builds the app. Test on a Mac before merging. To have GitHub check a branch without releasing it, run the **CI** workflow (`.github/workflows/ci.yml`) on it by hand from the Actions tab.

## Before the release PR

The app's *What's New* reads [WHATS_NEW.md](../WHATS_NEW.md), where PRs add their lines under `## Next`. Before opening the release PR from `dev` into `main`, give them their version and commit it to `dev`:

```sh
scripts/whats-new.sh stamp
```

It renames `## Next` to the version `scripts/next-version.sh` works out, so put any `[minor]` or `[major]` PR in `dev` first. Nothing on GitHub checks this before the merge; `scripts/whats-new.sh check` fails while `## Next` still has lines. If a release goes out unstamped anyway, it stamps its own build, so the app and the notes are still right, and warns: stamp `dev` with that version afterwards. More in [DEVELOPMENT.md](../DEVELOPMENT.md#whats-new).

## How the version is chosen

Versions are `MAJOR.MINOR.PATCH`, tagged `vX.Y.Z`. The first release is `v0.1.0`.

After that, the latest tag is bumped according to the commit and PR titles since it:

| The title contains        | Bump  | Example            |
| ------------------------- | ----- | ------------------ |
| nothing special           | patch | `0.3.1` → `0.3.2`  |
| `[minor]` or `#minor`     | minor | `0.3.1` → `0.4.0`  |
| `[major]` or `#major`     | major | `0.3.1` → `1.0.0`  |

To force a minor or major release, put the marker in the PR title, for example `Add a settings pane [minor]`. Upper or lower case both work, and so do a merge commit (GitHub puts the PR's title on the first line of its body) and a squash. The rest of a commit's body is ignored, so mentioning `[major]` or `[minor]` in a PR description cannot trigger an accidental bump.

When releasing, merge `dev` into `main` with a **merge commit** (not a squash) so `scripts/next-version.sh` still sees every PR's title since the last tag. If several commits are released together, the strongest marker among them wins.

To check what the next version would be, from a clone with tags fetched:

```sh
scripts/next-version.sh
```

## Signing and notarization

Without any setup, releases are ad-hoc signed. They work, but macOS blocks them on first open and the release notes tell people how to get past that.

To ship builds that open normally, add these five repository secrets (Settings › Secrets and variables › Actions). They need a paid Apple Developer account. All five must be set; if only some are, the release is ad-hoc signed and the run shows a warning.

| Secret                      | What it is                                                                                              |
| --------------------------- | ------------------------------------------------------------------------------------------------------- |
| `DEVELOPER_ID_P12_BASE64`   | Your **Developer ID Application** certificate and its private key, exported as `.p12`, then base64 encoded |
| `DEVELOPER_ID_P12_PASSWORD` | The password you chose when exporting the `.p12`                                                        |
| `APPLE_ID`                  | The Apple ID email of the developer account                                                             |
| `APPLE_TEAM_ID`             | The 10-character Team ID, from developer.apple.com › Membership                                         |
| `APPLE_APP_PASSWORD`        | An app-specific password for that Apple ID, made at account.apple.com › Sign-In and Security            |

To make the first one: in Keychain Access, find "Developer ID Application: …" under My Certificates, expand it, select the certificate and its key, export as `.p12`, then:

```sh
base64 -i DeveloperID.p12 | pbcopy
```

With the secrets set, the workflow imports the certificate into a temporary keychain and signs the app with it. `scripts/notarize.sh` sends the app to Apple with `xcrun notarytool submit --wait` and staples the ticket with `xcrun stapler staple`. The disk image is then built from the stapled app, signed, and notarized and stapled the same way, so both the image and the app inside it open without a warning, even offline. The keychain is deleted when the job ends.

Notarizing twice adds a few minutes to a signed release. Ad-hoc releases leave the disk image unsigned: an ad-hoc signature on it wouldn't get it past Gatekeeper, so it relies on the app's own signature.

## Updates

Installed copies find updates with [Sparkle](https://sparkle-project.org). Once a day they fetch

```
https://github.com/thatnaveenguy/skyslip/releases/latest/download/appcast.xml
```

They also fetch it as soon as the news feed names a newer version. When the Release workflow finishes, the Daily workflow publishes `latest.json` again with the latest release in `appVersion`, so awake Macs notice a release within about an hour, and a bad release reaches people that fast too. If the feed names no version, the daily check still finds the update.

GitHub always serves that link from the newest release, so each release only lists itself. The appcast gives the new version, its build number (Sparkle compares `CFBundleVersion`, the workflow's run number) and the zip's URL and EdDSA signature. The appcast also carries the version's lines from `WHATS_NEW.md` and those of the versions before it, five in all. The app shows the ones newer than itself with its *Update* button. Once someone installs it, the app downloads the zip, refuses it unless the signature matches `SUPublicEDKey` in `Support/Info.plist`, swaps and relaunches. With *Automatic Updates* on, it does that by itself: it downloads in the background, and silently swaps and relaunches once the panel is closed and the Mac is idle for 5 minutes or locked (falling back to install on quit).

The signing key is free and has nothing to do with Apple: it's an ed25519 key pair made by Sparkle's `generate_keys`. Set it up once:

```sh
swift build                                        # fetches Sparkle and its tools
.build/artifacts/sparkle/Sparkle/bin/generate_keys # makes the key in your login keychain and prints the public key
```

1. Put the printed public key in `SUPublicEDKey` in `Support/Info.plist`.
2. Export the private key and add it as the `SPARKLE_PRIVATE_KEY` repository secret:

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private-key.txt
   gh secret set SPARKLE_PRIVATE_KEY < sparkle-private-key.txt
   rm sparkle-private-key.txt
   ```

Keep the key in your keychain (or another safe place): every future update must be signed with it. If it's lost, installed copies can't update any more and people have to download the app again by hand.

Without `SPARKLE_PRIVATE_KEY` a release has no `appcast.xml` and the run shows a warning. Since installed copies always read the latest release's appcast, they won't see an update until a release that has one.

Ad-hoc signed builds are signed without the hardened runtime: under it macOS only loads frameworks from the same team, and an ad-hoc signature has no team, so the app couldn't load Sparkle. Developer ID builds keep the hardened runtime, which notarization needs.

## Installing from a release

From Terminal:

```sh
curl -fsSL https://github.com/thatnaveenguy/skyslip/releases/latest/download/install.sh | sh
```

Each release attaches its own `install.sh`: `scripts/install-script.sh` fills in `Support/install.sh.template` with the product name, the version, the zip's URL and the zip's SHA-256. The script downloads the zip, refuses it unless the checksum and the app's code signature check out, quits a copy running from the same place, puts the app in `/Applications` (or `~/Applications` if `/Applications` isn't writable) and opens it. It refuses to run as root, so the app stays owned by the user and Sparkle can replace it without a password.

Why there's no **Open Anyway** step: Gatekeeper only checks files that carry the `com.apple.quarantine` flag, which browsers, Mail and AirDrop add to what they download. `curl` doesn't add it, and when Sparkle updates the sandboxed app, its unsandboxed `Installer.xpc` / `Autoupdate` helper verifies the EdDSA signature and clears `com.apple.quarantine` before replacing the bundle. So an ad-hoc signed app installed this way opens without asking, and so do its updates. This trusts the download instead of Apple's malware scan, which is why the script checks the checksum and Sparkle checks the EdDSA signature.

To test the script without a release, serve a zip and the script from your Mac (`ZIP_URL` points the script at it):

```sh
ZIP_URL=http://127.0.0.1:8000/SkySlip-X.Y.Z.zip scripts/install-script.sh dist/SkySlip-X.Y.Z.zip X.Y.Z > dist/install.sh
(cd dist && python3 -m http.server 8000 --bind 127.0.0.1) &
curl -fsSL http://127.0.0.1:8000/install.sh | sh
```

Or by hand:

1. Download `SkySlip-X.Y.Z.dmg` from the [latest release](https://github.com/thatnaveenguy/skyslip/releases/latest).
2. Open it and drag `SkySlip` onto `Applications`. (Or download the zip, unzip it and move `SkySlip.app` to Applications.)
3. Open it. Needs macOS 14 or later, on Apple silicon or Intel.

If the release notes say the build is not notarized, macOS refuses the first time. Open **System Settings › Privacy & Security**, scroll to Security and click **Open Anyway**. On macOS 14 you can instead right-click the app and choose **Open**.

To check the download against its checksum, put it and its `.sha256` file in one folder and run:

```sh
shasum -a 256 -c SkySlip-X.Y.Z.dmg.sha256
```

## Building a release locally

```sh
# UNIVERSAL=1 is what releases ship: Apple silicon and Intel. Without it you get the architecture of the Mac you're on.
UNIVERSAL=1 scripts/bundle.sh                                  # version 0.1.0, build 1, from Support/Info.plist
UNIVERSAL=1 VERSION=0.3.1 BUILD_NUMBER=42 scripts/bundle.sh    # stamp a version
UNIVERSAL=1 SIGN_IDENTITY="Developer ID Application: …" scripts/bundle.sh
scripts/dmg.sh                                     # build/SkySlip.dmg from build/SkySlip.app
```
