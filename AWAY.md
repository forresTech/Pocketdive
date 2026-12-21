# Away access for iPhone and Mac

This fork adds an optional internet connection for up to two Macs with one active viewer per host. It uses its own relay and a separate Keychain identity. Existing browser and local invitations still work in their original modes.

## Set up and connect

Unlock Pocketdive with Touch ID, Face ID or your iPhone passcode when you open it or return from the background. If you cancel, your saved computers stay hidden and status checks stay off. Tap **Unlock Pocketdive** to try again. An active voice session continues while Pocketdive is locked. You can tap **End voice session** without unlocking.

1. Open Pocketdive on the Mac. Allow Screen Recording, then allow Accessibility if you want Pocketdive to control Skydive’s mic. Reopen the app if requested. Set up Skydive in ChatGPT once, start muted and check that BlackHole 2ch is installed. Keep both voice switches on in Settings → Advanced.
2. Choose **Turn on Away access** and wait for **Online**. Open **Pair iPhone** in private. Anyone with this reusable QR can view the main screen and give Skydive voice commands while Away access is on.
3. On iPhone open Pocketdive → **Pair a computer** → **Scan QR code**. Check the Mac name and service domain, then tap **Save computer**. Never share, log or screenshot the invitation.
4. Tap the saved Mac. The phone checks the service while the list is visible. **Online** means the Mac has registered. It cannot guarantee that screen or voice permissions are working. **In use** means another session is active or connecting. **Offline** can mean a locked or sleeping Mac, disabled sharing, a connection in progress after a drop, or revoked pairing.
5. Tap the mic and allow microphone access. Pocketdive opens the signed Skydive installation in your home folder when available, falling back to the copy bundled with ChatGPT. If Skydive exits during startup, Pocketdive retries once. Wait for **Skydive is listening** before speaking. Other apps using the default input can hear you. Tap the mic to mute. Check Skydive on the Mac if mute cannot be confirmed. The phone has no remote keyboard, pointer or Mac audio playback.
6. While unmuted, switch apps to keep talking. The microphone stays on even if the iPhone locks. Pocketdive pauses screen requests until you unlock the app again. Calls or other audio interruptions can stop the mic. It never unmutes automatically.
7. Tap **×** to disconnect. Leaving the app while muted also disconnects. If Wi-Fi changes to mobile data mid-session, reconnect if necessary.

Keep your Mac physically secure, awake and unlocked. Locking or sleeping ends the session. An enabled listener can resume after the local unlock notification. If it stays offline, turn Away access on again. Quitting or restarting requires turning it on locally. No login or lock settings change. To test before leaving, turn off Wi-Fi on your phone, reconnect over cellular, check the feed, speak, mute, disconnect and verify the Mac input was restored.

## View a Mac from another Mac

**Pocketdive Viewer** is a separate window. It can run alongside the menu bar host. It shares the iPhone client’s pinned connection, Away service and direct or relayed transport. The receiving Mac needs Away access enabled. Disconnect any other viewer first.

1. Open **Pocketdive Viewer** and unlock with Touch ID or your Mac password.
2. Choose **Pair a Computer → Scan QR Code** and allow camera access.
3. On iPhone build 12 or later, press and hold the remote Mac in Computers. Choose **Pair a Mac Viewer → Show Private Code** and authenticate. Alternatively use **Pair iPhone** on the remote Mac itself.
4. Show the code to the viewing Mac’s camera. Check the computer and domain, then choose **Save Computer**. The phone hides the QR after a minute. The invitation itself remains usable until revoked on the host.
5. Choose **View** for the screen and **Talk to Skydive** to unmute. Double-click to zoom and scroll to pan. The mouse and keyboard stay local. Mute or disconnect when finished. Locking the viewer, hiding the app or minimising the window ends the live session.
6. From Computers choose **Quick Task** to type or dictate a request for an Away Mac running build 14 or later. Sending uses the same speech handoff on the receiving Mac as the iPhone. Acknowledgement means the Mac accepted the request. Check before retrying an uncertain delivery.

Right-click a row to forget it on this Mac. Revoke all copies using the host’s Away menu if a code is exposed.

## Quick Task

Use iPhone build 9 or later and Mac build 14 or later. Open the gear in Pocketdive on your iPhone. Select a default Away Mac, allow the microphone and speech recognition, and enable Live Activities. Add **Pocketdive → Quick Task** in Control Centre or replace a control when customising the Lock Screen. The control requires an unlocked device and starts a Live Activity without requiring the viewer. It uses the phone's on-device speech recognizer, which must be available for the current language.

On iPhone build 11 or later, tap a Mac in the Lock Screen Live Activity or expanded Dynamic Island while speaking to change the destination for this task only. The checkmark shows which Mac will receive it. Leave the selection alone to use your saved default.

Turn on **Ask Every Time** in Pocketdive Settings to start without a selection. You can pick while speaking or tap a Mac under **Send to…** within 15 seconds after recording ends. If you leave it unanswered, the phone discards the task. The Live Activity shows computer names and keeps the transcript private.

Speak one short task, then pause for two seconds or tap the finish button. Cancel with × before sending. The phone discards empty, overlong or interrupted recordings. It sends the transcript to your selected Mac over the pinned tunnel, without requesting any desktop frames. There is no offline queue. If delivery is uncertain, check the Mac before retrying.

**Delivered to Mac** means the menu app accepted the request. Skydive may still need a permission, a confirmation or help. The Mac speaks the request into BlackHole followed by “Once you’re done, please close yourself.” Other apps using the same input can hear it. Pocketdive then tries to mute Skydive and restores the previous input after confirming mute. For an instance it launched, Pocketdive can also request a normal quit if it observes the task control become enabled and then stay disabled with the mic muted. Missing task controls or a pre-existing instance prevent this fallback. Check Skydive if closing matters for usage.

## Update an existing Mac

Open the signed **Update Pocketdive** app from the update ZIP and choose **Update Pocketdive**. It checks the installed app in Applications, ends the local session, swaps in a newer build from the same publisher, and opens it. Turn Away access back on. Each Mac keeps its own settings and pairing. The updater includes no registration file. To build it, set `POCKETDIVE_SIGNER` and run `bash Updater/build.sh /path/to/Pocketdive.app /path/to/output-directory` with a signed, stapled app and an empty output directory. Notarize and staple the updater before transferring it.

## Add a second Mac

Use a different host registration key for each Mac. Keep the first Mac’s configuration and pairing intact. In the same relay service, set `SECOND_HOST_SHA256` to the digest of the second registration key, then deploy the two-host relay. Omit the second variable for a single Mac. Removing it and redeploying disables the second registration. A relay restart briefly interrupts connections.

Privately transfer a signed app and the second Mac’s own `away.json`. Keep the JSON outside the app and out of Git and notarization submissions. The file contains only the service domain and the second host key. On the second Mac, copy Pocketdive to Applications. Open **Settings → Set up Away access…** in its menu and select the file. Confirm the service, allow the requested permissions and complete microphone setup if needed. Importing never replaces a registration or starts sharing. Turn on Away access, scan that Mac’s pairing code and save it alongside the first Mac. Close the current session before selecting another Mac on the phone. Delete the transfer copies after setup.

## Stop and revoke

Switch **Away access** off on the Mac to end the session and stop accepting connections. To invalidate all saved internet invitations, turn it off and choose **Revoke old invitations and turn on…**. Confirm, then scan the new code only on devices you trust. This rotates the Away identity only. Forgetting the computer on one iPhone removes its local copy only.

## Operation and privacy

The Mac opens an outbound secure WebSocket. Its Pocketdive TLS listener binds only to a random loopback port. The iPhone keeps its invitation in device-only Keychain and checks status with a derived ticket every 15 seconds while the list is active. The relay uses one in-memory slot per authorised Mac, checks the host credential against a configured SHA-256 hash, and admits one phone with a matching ticket. There is no database. Unpaired status requests return 404.

The apps exchange encrypted WebRTC descriptions. **Direct** carries pinned TLS over an ordered WebRTC data channel. Only signalling, presence and keepalives need the relay. **Relay** forwards the same TLS stream over WebSockets when the direct route cannot open. Mobile networks can require this path, which incurs bandwidth charges. Direct sessions cap at 15 frames per second, relayed sessions at 4. Unchanged JPEGs use a short acknowledgment. Closing the viewer stops media.

The relay sees the host registration key, derived status ticket, connection times, traffic volume and network metadata. It never needs the pairing secret or Mac private key. The phone checks the certificate pin before authenticating the inner session. The relay can interrupt service. Cloudflare STUN and the hosting provider can observe connection metadata. This fork has not had an independent security review.

## Build and provision a separate deployment

Use the Apple silicon and Go prerequisites in [HANDOFF.md](HANDOFF.md). Build the Mac with `bash setup-mac.sh`. The iOS build runs `scripts/ios-transport.sh` to compile the same Go transport into an arm64 static library for the device or Apple silicon simulator. Use your own team and stable bundle ID. Keep the generated library, credentials and profiles outside Git.

Deploy one replica using `Host/Dockerfile` with `Host` as its build context. Set `PORT` and a private `HOST_SHA256` variable. Expose HTTPS with WebSocket support. The health endpoint is `GET /health`. Generate a random 32-byte host key, encode it as unpadded base64url (43 characters), and use the lowercase hex SHA-256 of that encoded string without a trailing newline for the server variable. Keep the key private. Store the key and service hostname in a JSON object with string fields `key` and `domain` in `~/Library/Application Support/Pocketdive/away.json`, mode 0600. Use the hostname alone, without a scheme or path. Restart the menu app. The presence of this file selects the Away setup panel. No listener starts until local approval.

Run `cd Host && go test -race ./... && go vet ./...`. The transport tests use an isolated local service by default. With the listener for the registration under test stopped, set `POCKETDIVE_TEST_CONFIG` to the absolute configuration path and run `go test -count=1 -v ./away` from Host to exercise both paths on your own deployment with synthetic bytes.
