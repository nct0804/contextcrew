# Notarizing Contextcrew

Studied 2026-12-24. Nothing here has been run against Apple's notary service yet.

## Where we stand

| Requirement ([Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)) | Contextcrew today |
| --- | --- |
| Signed with a Developer ID Application certificate. Ad hoc and Apple Development certificates are refused. | No. [release-macos.sh](../release-macos.sh) signs ad hoc. This Mac has only an Apple Development identity. |
| Hardened Runtime | No. [build-macos.sh](../build-macos.sh) does not pass `--options runtime`. |
| Secure timestamp | No. `--timestamp` is not passed. |
| No `get-task-allow` entitlement | Yes. The build passes no entitlements. |
| Linked against the macOS 10.9 SDK or later | Yes. The target is macOS 14. |

`notarytool` 1.1.0 and Xcode 26.3 are installed.

## What it costs

- The Apple Developer Program is [99 USD per membership year](https://developer.apple.com/programs/enroll/), with regional pricing. Fee waivers are for nonprofits, schools and government bodies.
- Individuals enroll with their legal name, and need an Apple Account with two-factor authentication ([same page](https://developer.apple.com/programs/enroll/)).
- Only the Account Holder can [create a Developer ID certificate](https://developer.apple.com/support/developer-id/).
- If the membership lapses, already signed apps [keep installing and running](https://developer.apple.com/support/developer-id/). Signing new builds after the certificate expires needs a membership again.

**Privacy.** The signature carries the certificate holder's name, so every download would name the owner. `release-macos.sh` currently signs ad hoc to avoid this. An individual membership cannot show a project name instead; an organization needs a legal entity and a D-U-N-S number.

## What users would gain

Today a browser download is blocked on first open, and the user has to choose **Open Anyway** in Privacy & Security ([Apple](https://support.apple.com/en-us/102445)). After notarization they get the ordinary confirmation for a downloaded app.

The `curl` install line shows no warning today and would not change.

Inference, to be tested: Accessibility approval should survive updates once every release is signed with the same Developer ID, because the signing requirement stays stable. [The guide](guide.md#update-and-uninstall) says updates may currently ask again.

## Hardened Runtime and our code

Apple says it [does not affect most apps](https://developer.apple.com/documentation/security/hardened-runtime). Reading the source, I expect Contextcrew to need no entitlements:

- It runs `codex`, `claude` and `lsof` as separate processes.
- It drives Claude through the Accessibility API, which the user approves in System Settings.
- It opens a `.command` file in Terminal. No Apple events are sent.
- It loads no plug-ins and generates no code at run time.

This is from reading the code. A signed build still has to be checked by hand: Claude sync, usage readings, imports and **Continue in Terminal**.

## Changes needed

1. Enroll, then create a Developer ID Application certificate.
2. Store notary credentials once, so no password enters the repo. Use an [app-specific password](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow):

   ```sh
   xcrun notarytool store-credentials contextcrew-notary --apple-id <apple-id> --team-id <team-id>
   ```

3. In `build-macos.sh`, add `--options runtime --timestamp` when the identity is a Developer ID. Local ad hoc builds stay as they are.
4. In `release-macos.sh`, sign with the Developer ID, then submit, staple and zip again. A ZIP [cannot be stapled itself](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow):

   ```sh
   ditto -c -k --keepParent .build/Contextcrew.app .build/Contextcrew.zip
   xcrun notarytool submit .build/Contextcrew.zip --keychain-profile contextcrew-notary --wait
   xcrun stapler staple .build/Contextcrew.app
   ditto -c -k --keepParent .build/Contextcrew.app .build/Contextcrew.zip
   ```

   Compute the SHA-256 after the second zip.
5. Verify before publishing:

   ```sh
   codesign -vvv --deep --strict .build/Contextcrew.app
   spctl -vvv --assess --type exec .build/Contextcrew.app
   xcrun stapler validate .build/Contextcrew.app
   ```

   If Apple rejects a build, `xcrun notarytool log <submission-id> --keychain-profile contextcrew-notary` lists why.
6. Update the "not notarized" text in the README and the guide.

Apple reports that [98 percent of submissions finish within 15 minutes](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## Decide before the first signed release

The bundle identifier is `io.github.nct0804.contextcrew`. It was changed in 0.1.3, which also moves saved preferences, so signing does not need another change. Moving to a Developer ID will probably ask users to approve Accessibility once more.
