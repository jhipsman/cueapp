# Cue on TestFlight (Apple TV and iPhone)

GitHub's Mac runners build, sign and upload Cue to TestFlight, so no Mac is
needed. Signing uses Apple's cloud-managed distribution certificate: Xcode
creates it and the provisioning profiles in your Apple account, with an App
Store Connect API key. Nothing to export, no .p12, no profile files.

Both apps live on **one** App Store Connect record with bundle ID
`me.cuetv.app` (tvOS and iOS ticked), so TestFlight shows one "Cue" with a
build for each. Simulator and development builds keep `me.cuetv.appletv`.

These are **internal-only** TestFlight builds of the full Cue, for you and
up to 100 people on your App Store Connect team. They need no App Review and
can't be sent to external testers or the App Store.

## One-time set-up in your Apple account

1. **Agreement.** Sign in at <https://appstoreconnect.apple.com>, open
   **Business**, and accept the latest agreement if one is waiting. Apple
   won't let you add an app until it's signed.
2. **Team ID.** At <https://developer.apple.com/account>, scroll to
   **Membership details** and copy the 10-character **Team ID**.
3. **App ID.** At <https://developer.apple.com/account/resources/identifiers/list>
   click **+**, choose **App IDs** > Continue > **App** > Continue. Description
   `Cue`, **Explicit** Bundle ID `me.cuetv.app`, no extra capabilities,
   Continue > Register.
4. **App record.** In <https://appstoreconnect.apple.com/apps> click **+** >
   **New App**. Tick **iOS** and **tvOS**. Name: `Cue` (store names are unique
   across all of Apple, so if it's taken try something like `Cue Home`; the
   name under the icon on your TV stays "Cue"). Language English (U.S.),
   Bundle ID `me.cuetv.app`, SKU `cue`, User Access **Full Access**. Create.
5. **API key.** In App Store Connect: **Users and Access** > **Integrations**
   > **App Store Connect API** > **Team Keys**. If you see Request Access,
   click it and accept first. Click **Generate API Key** (or **+**), name it
   `GitHub TestFlight`, Access **Admin** (cloud signing needs it), Generate.
   Copy the **Issuer ID** (top of the page) and the key's **Key ID**, then
   click **Download API Key**. Apple lets you download the .p8 file once.
6. **GitHub secrets.** At
   <https://github.com/jhipsman/cueapp/settings/secrets/actions> click **New
   repository secret** four times:
   - `APPLE_TEAM_ID`: the Team ID
   - `ASC_KEY_ID`: the Key ID
   - `ASC_ISSUER_ID`: the Issuer ID
   - `ASC_KEY_P8`: open the downloaded `AuthKey_XXXXXXXXXX.p8` in Notepad and
     paste all of it, including the BEGIN and END lines.
   Then delete the .p8 from Downloads (or keep it somewhere private).

## First build

7. <https://github.com/jhipsman/cueapp/actions/workflows/testflight-appletv.yml>
   > **Run workflow** > Run. It takes about 15 to 25 minutes, then Apple
   processes the build for another 5 to 30.
8. **Testers.** In App Store Connect open Cue > **TestFlight**. Next to
   **Internal Testing** click **+**, name the group `Me`, keep **Enable
   automatic distribution** ticked, Create. Click **Invite Testers**, tick
   yourself, Add.
9. **On the Apple TV**, install **TestFlight** from the App Store, signed in
   with the same Apple Account (or redeem the code from the invite email).
   Cue appears there: Install.
10. **On your iPhone**: in GitHub, **Actions** › **iPhone to TestFlight** ›
    **Run workflow**. Install **TestFlight** from the App Store on the
    iPhone, signed in with the same Apple Account, and install Cue from it.
    The iPhone build uses the same app record, key and secrets, so steps 1 to
    6 aren't repeated.

## Keeping a build fresh

Internal builds expire 90 days after upload. Each workflow (Apple TV and iPhone) runs by itself on
the 1st of every month, so a new build lands in TestFlight about every 30
days and the TestFlight app updates it. Run it by hand (step 7) any time you
want the latest Cue sooner.

## If a run fails

- "Missing repository secrets": step 6.
- "No profiles for 'me.cuetv.app'" or "Cloud signing permission error": the
  key isn't Admin (step 5) or the App ID is missing (step 3).
- "Error Downloading App Information" / "no suitable application records":
  the app record is missing or has another bundle ID (step 4).
- To stop all uploads, revoke the key in step 5's page.

The work is in `tools/apple/testflight.sh` (project, scheme, sdk), shared by
the Apple TV and iPhone workflows.
