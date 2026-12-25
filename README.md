# buttercup

A private iPhone app for two people: audio and video calls with face effects and a notes widget. It's built in Swift and SwiftUI for iOS 18 and newer, with a Supabase backend and LiveKit for calls. See [.claude/context/product.md](.claude/context/product.md) for the full picture.

**Status:** the backend, sign-in, pairing and calls work. Calls only ring while the other person has the app open; ringing a closed or locked phone comes later with CallKit. Notes are still being built.

## Requirements

- A Mac with Xcode 26 (an iOS 18 Simulator runtime to test the oldest supported version)
- [Docker Desktop](https://www.docker.com/products/docker-desktop/), running
- Homebrew tools:

  ```sh
  brew install supabase/tap/supabase livekit livekit-cli deno
  ```

## Quick start

1. Clone and start the local backend. The first run downloads Docker images and takes a few minutes.

   ```sh
   git clone https://github.com/AdamFilch/social-app.git
   cd social-app
   supabase start
   ```

   This applies the migrations and loads the test data in `supabase/seed.sql`.

2. Open `Buttercup.xcodeproj` in Xcode, pick the **Buttercup** scheme and an iPhone simulator, and press Run. Debug builds already point at your local backend.

3. In the sign-in sheet, tap **1A Adam** in the "Debug build only" box. Debug builds sign the test accounts in with one tap; Release builds only offer Sign in with Apple.

Adam is already paired with a partner in the test data, so you land straight on the tabs.

To run it on your own phone instead, see [Running on your iPhone](#running-on-your-iphone).

## Test accounts

| Button | Account | What you'll see |
| --- | --- | --- |
| 1A | Adam (`adam@example.com`) | Paired with 1B, goes straight to the tabs |
| 1B | Partner (`partner@example.com`) | Paired with 1A, goes straight to the tabs |
| 2A | Test 2A (`2a@example.com`) | Paired with 2B, goes straight to the tabs |
| 2B | Test 2B (`2b@example.com`) | Paired with 2A, goes straight to the tabs |
| 3A | Stranger (`stranger@example.com`) | Not paired, goes to the pair screen |
| 3B | Test 3B (`3b@example.com`) | Not paired, goes to the pair screen |

All six use the password `password`. Their ids start with `1111`, `2222`, `5555`, `6666`, `3333` and `7777`.

### Try pairing

1. Run the app on two simulators (in Xcode, pick a second simulator and press Run again).
2. Tap **3A** on one and **3B** on the other.
3. On one, copy the invite code from the pair screen. On the other, paste it under "Or paste their code" and tap **Pair**.

Both move on to the tabs within a few seconds. Run `supabase db reset` to unpair them again.

### Try a call

Calls need LiveKit and the functions server, each in its own terminal:

```sh
livekit-server --dev --bind 0.0.0.0
```

```sh
cp -n supabase/functions/.env.example supabase/functions/.env
supabase functions serve --env-file supabase/functions/.env
```

Ringing is a row in the `calls` table that reaches the other phone over Realtime, so the person you call must have the app open. LiveKit only carries the audio and video; you answer in the app, not in LiveKit.

1. Run the app on two simulators: in Xcode, pick a second simulator from the destination menu next to the scheme and press ⌘R. If Xcode asks whether to stop the first one, choose **Add**.
2. Tap **1B** on one and **1A** on the other.
3. On partner's Calling tab, tap **Audio** or **Video**. Adam's simulator shows "Partner is calling"; tap **Answer**.

Two simulators on one Mac can't both send audio and video reliably, so use them to check ringing, answering, hanging up and call history. To check the media itself, use a browser as the other side (below), or your iPhone (see [Testing with one iPhone and a simulator](#testing-with-one-iphone-and-a-simulator)).

### Test audio and video with a browser

The browser joins the call's LiveKit room in Adam's place.

1. In Chrome, open https://meet.livekit.io and choose the **Custom** tab. Safari may block the connection to `ws://127.0.0.1`.
2. On the simulator, tap **1B** and then **Video**. It shows "Calling Adam…" and is already in the room.
3. Get a token for that room:

   ```sh
   ROOM=$(docker exec supabase_db_buttercup psql -U postgres -tAc \
     "select room_name from calls where status='ringing' order by created_at desc limit 1")
   lk token create --api-key devkey --api-secret secret --join --room "$ROOM" --identity web --valid-for 1h
   ```

4. Mark the call answered, so the simulator moves to the in-call screen instead of giving up after 45 s:

   ```sh
   docker exec supabase_db_buttercup psql -U postgres -c \
     "update calls set status='answered', answered_at=now() where room_name='$ROOM'"
   ```

5. In the browser, enter the server URL `ws://127.0.0.1:7880`, paste the token and connect.

The browser should show the simulator's video (a bundled test clip, since the simulator has no camera), and the simulator should show your webcam and play your mic. Mute and Camera off on the simulator should take effect in the browser.

## Running on your iPhone

Use a real phone for anything the simulator can't do well, such as pinching and rotating stickers, drawing with your finger, or the camera. The phone talks to the backend running on your Mac.

Your phone can't reach `127.0.0.1` (on the phone, that address means the phone itself), so the app uses your Mac's local network name instead. The name finds the Mac on whatever IP it has, so you set it up once and it keeps working when you change networks.

1. **Put the phone on the same Wi-Fi as the Mac** and find the Mac's local name:

   ```sh
   scutil --get LocalHostName
   ```

   The rest of these steps use `YOUR-MAC.local` as the example. Use your own name with `.local` added.

2. **Point the app at the Mac.** Copy the example config and put your Mac's name in it:

   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```

   `Config/Local.xcconfig` is gitignored and overrides the Debug `SUPABASE_URL` from `Config/Debug.xcconfig`. Delete it to go back to `127.0.0.1`. Keep the `/$()/` in the URL, because a plain `//` starts a comment in `.xcconfig` files. The simulator can reach this address too, so you can leave the file in place.

3. **Set up signing.** In Xcode, select the **Buttercup** target, open **Signing & Capabilities** and choose your team (a free Apple ID works). If the bundle ID `com.adamfilchoir.buttercup` is taken, change it to one of your own. Don't commit these changes to `project.pbxproj`.

4. **Turn on Developer Mode** on the phone (Settings › Privacy & Security › Developer Mode). This is needed only the first time, and the phone restarts.

5. **Start the backend:**

   ```sh
   supabase start
   ```

6. **Run it.** Plug in the phone (or pair it over Wi-Fi in Xcode under Window › Devices and Simulators), pick it as the run destination and press ⌘R.

7. **Trust your developer profile.** After the first install, iOS won't open the app until you trust it under Settings › General › VPN & Device Management.

8. **Allow local network access.** The first time the app runs, iOS asks to let buttercup find devices on your local network. Tap **Allow**. Without it the phone can't reach the Mac.

9. **Sign in** by tapping **1A** in the sign-in sheet.

With a free Apple ID, the app stops opening after 7 days. Press ⌘R again to reinstall it.

**If the phone can't connect:**

- Check that the phone and the Mac are on the same Wi-Fi. Guest networks often block devices from reaching each other.
- On the phone, turn on buttercup under Settings › Privacy & Security › Local Network.
- If macOS asks whether Docker can accept incoming connections, allow it. You can also check System Settings › Network › Firewall.
- After the Mac joins a different network, restart `livekit-server` if you test calls, because it picks the address it gives out for calls when it starts. You don't need to edit any config.

## Testing with one iPhone and a simulator

Your iPhone is one side and a simulator on your Mac is the other. Both talk to the backend running on the Mac. This is the best way to test calls, because the phone sends a real camera and mic.

1. **Set up the phone** by following [Running on your iPhone](#running-on-your-iphone), up to the point where the app runs on it.

2. **Point calls at the Mac.** In `supabase/functions/.env`, set:

   ```sh
   LIVEKIT_URL=ws://YOUR-MAC.local:7880
   ```

   This is the address the app gets for joining a call. Leave `LIVEKIT_API_URL` as it is, because the functions use it from inside Docker.

3. **Start the call servers**, each in its own terminal, alongside `supabase start`. This is the same `--bind 0.0.0.0` command as everywhere else; without it, dev mode only accepts connections from the Mac itself and calls fail with "Couldn't reach".

   ```sh
   livekit-server --dev --bind 0.0.0.0
   ```

   ```sh
   supabase functions serve --env-file supabase/functions/.env
   ```

   If `supabase functions serve` was already running, restart it so it reads the new `LIVEKIT_URL`.

4. **Run on both devices.** With the phone as the run destination, press ⌘R. Then pick an iPhone simulator and press ⌘R again. When Xcode asks whether to stop the app on the phone, choose **Add** so both stay running.

5. **Sign in.** Tap **1A** on the phone and **1B** on the simulator.

6. **Make a call** from either device and answer it on the other. Keep the app open on both, because ringing only works while the app is open. The phone shows the simulator's test clip, and the simulator shows the phone's camera and plays its mic.

To test pairing instead, tap **3A** on one device and **3B** on the other, then follow [Try pairing](#try-pairing).

**If sign-in works but calls fail:** `LIVEKIT_URL` or the `--bind` flag is the likely cause. If macOS asks whether `livekit-server` can accept incoming connections, allow it.

## Running the tests

The backend has two test suites. Run them with the local stack up:

```sh
supabase db reset   # rebuild the database from scratch
supabase test db    # database tests (pgTAP)
supabase db lint    # schema lint
```

The Edge Function tests also need LiveKit and the functions server, each in its own terminal:

```sh
livekit-server --dev --bind 0.0.0.0
```

```sh
cp -n supabase/functions/.env.example supabase/functions/.env
supabase functions serve --env-file supabase/functions/.env
```

Then:

```sh
supabase status -o env > supabase/functions/tests/.env
deno test --allow-net --allow-env --allow-read --env-file=supabase/functions/tests/.env supabase/functions/tests/
```

If the first requests fail with 502 or 503, the functions server is still starting. Wait a few seconds and run the tests again.

## Security design

The app holds private calls, notes and recordings for two people, so the main rule is that nobody outside a pair can read anything.

**Access control**

- Every table has row-level security. At most, you can read your own rows and your current partner's, and access ends when the pair does.
- The same rules cover stored files. A sound can only be uploaded into its owner's folder.
- Sensitive changes, such as pairing, go through database functions that check the caller. Those functions fix their `search_path`, and signed-out users cannot run them.
- Edge Functions take the user from the verified access token, never from the request body. A call you are not part of returns "not found".

**Pairing codes**

- Codes come from a cryptographic random source, work once and expire after an hour.
- After five recorded attempts in ten minutes, further tries are refused.

**Checks on every pull request**

- Database tests sign in as a stranger and expect to see nothing. CI rejects a new table, policy or function that arrives without a stranger test.
- gitleaks scans the full history for secrets, CodeQL scans the TypeScript, and the Supabase security advisors must report no warnings.
- Applied migrations cannot be edited, and GitHub Actions are pinned to commit hashes.
- Pull requests that touch migrations, sign-in, pairing or the pipeline itself are treated as high risk by the merge rules.

**Known limits**

- CodeQL does not cover the Swift code yet.
- There is no written threat model yet.

## Local addresses

| What | URL |
| --- | --- |
| API | http://127.0.0.1:54321 |
| Postgres | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |
| Studio (database browser) | http://127.0.0.1:54323 |
| LiveKit | ws://127.0.0.1:7880 |

Stop everything with `supabase stop`.

## Project layout

| Path | What |
| --- | --- |
| `Buttercup/` | The iOS app |
| `ButtercupKit/` | Swift package with the Supabase client, models and session state |
| `supabase/migrations/` | Database schema, security rules and functions |
| `supabase/functions/` | Edge Functions (call start, answer and end) |
| `supabase/tests/database/` | Database tests |
| `supabase/seed.sql` | Local test data |
| `.claude/` | Product specs, designs and tickets |

Release builds and `supabase db push` target the owner's hosted Supabase project. To host your own copy, create a Supabase project, run `supabase link` and `supabase db push`, and put your project's URL and anon key in the Release build settings.
