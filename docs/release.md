# Releasing MacMode

Local builds use `./build.sh`. No Apple membership is needed to build the source for your own Mac. The instructions below are for maintainers who distribute a signed and notarized app.

## Prepare and submit

Use full Xcode with an Apple Developer Program account that can sign with Developer ID. Check that Xcode → Settings → Apple Accounts lists the correct team. Keep credentials and certificates out of the repo. Update both version fields in `Info.plist` for each new release.

```sh
./release.sh prepare YOURTEAMID
./release.sh submit
```

Replace `YOURTEAMID` with the ten-character team ID. Preparation runs tests and creates an ad-hoc signed universal archive with Hardened Runtime in `build/release/<version>-<build>/`. Submission asks Xcode to manage signing and upload to the Apple notary service. Wait for acceptance. If upload status is uncertain, check Organizer before retrying.

### Xcode Organizer option

For interactive or cloud-managed signing, run only **prepare**, then open the resulting `MacMode.xcarchive`. In Organizer, select **Distribute App → Custom → Direct Distribution → Upload**, select your team and choose **Automatically manage signing**. Check that the preview shows **Developer ID Application** and both architectures, then upload. Wait for **Ready to distribute**. Choose **Show in Finder** on the Organizer archive to locate the copy that holds the notarization result.

## Package and publish

```sh
./release.sh package "/path/to/accepted/MacMode.xcarchive"
```

Omit the path if the original archive holds the submission. The command exports the notarized app, checks the team, build, signatures, ticket and Gatekeeper, then verifies the ZIP after extraction. Use the printed SHA-256 to identify the new file. Never publish the staging app or a ZIP from a previous run.

Create a GitHub pre-release with a tag matching the version (for example `v2.1.1`), upload only the final `MacMode.zip` and include the digest. The **Verify MacMode download** workflow fetches that public asset on a separate Mac and repeats the checks without launching MacMode or changing power settings. Confirm the workflow succeeded and its digest matches before promoting the pre-release to latest. The stable link is `https://github.com/ZinfromK/MacMode/releases/latest/download/MacMode.zip`.
