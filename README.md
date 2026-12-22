# Lab Equipment — an offline-first equipment app

[![tests](https://github.com/thewatercarrier/offline-equipment-app/actions/workflows/tests.yml/badge.svg)](https://github.com/thewatercarrier/offline-equipment-app/actions/workflows/tests.yml)

A small system for lending lab equipment and handing out supplies, built to
keep working **without an internet connection**.

Every lab has a tablet. Someone scans the QR code on a device (say, a
Raspberry Pi) and the tablet records "Alice took it". If the tablet is offline,
it keeps the record and sends it to the server later.

Offline tablets can disagree: two of them may lend the same board to two
different people. The system never throws a record away, because it describes
something that really happened. Instead, every tablet and the server compute the
same picture of who has what, and anything that doesn't add up shows up in a
**Needs attention** list, in plain words, for the lab manager to confirm or fix.

The full list of rules is in [SPEC.md](SPEC.md).

## Screenshots

| Needs attention (iPad) | Save anyway |
|---|---|
| ![A supply went below zero: the tablet explains it in plain words and offers Fix or Confirm](docs/screenshots/ipad-needs-attention.png) | ![The tablet thinks there is not enough in stock, but the person can save anyway](docs/screenshots/save-anyway.png) |

| Fixing a double checkout | On a phone |
|---|---|
| ![The lab manager picks who really has the Jetson Nano](docs/screenshots/fix-who-has-it.png) | ![The same board was checked out twice; the phone shows a new thing to check](docs/screenshots/iphone-flag.png) |

## How it works, in short

1. Every operation gets an id (`T1-3` = the 3rd operation on tablet T1) and a
   timestamp from a **hybrid logical clock**: real time, plus a small counter so
   one tablet's operations always stay in order.
2. All operations are put in **one fixed order by when they happened**. A tablet
   whose clock is wrong can't jump ahead: an operation is never ordered later than
   the moment the server first saw it, and it gets flagged.
3. The current state (who holds what, how much stock is left) is never stored
   as a fact. It is **recomputed from scratch** by replaying every operation in
   that order. Nothing is rejected; things that don't add up (a board checked out
   twice, stock below zero) become **flags**.
4. A tablet saves new operations locally and syncs them when it can. If the
   network fails, it waits a bit longer after each failure before trying again.
5. The server writes every operation to a log file before it answers, so a
   restart loses nothing.

## Technologies

| What | Used for |
|---|---|
| **Dart** | All of the logic. One engine is shared by the command-line tool, the server and the app, so the rules exist in exactly one place. |
| **Flutter** | The iOS app (iPad and iPhone). |
| **SQLite** (`sqflite`) | The app's local database. New operations are saved in a single atomic write, so a crash can never leave half a record. |
| `dart:io` | A small HTTP server that keeps the log in memory. |
| `mobile_scanner`, `qr_flutter` | Scanning QR codes with the camera, and showing demo QR codes. |
| `connectivity_plus`, `battery_plus` | Reading the network type and battery level. |
| `crypto` | Checking the lab manager's PIN against a hash. |
| **Python** | Test tools only: an independent second implementation used to check the Dart engine. |

## Folders

| Folder / file | What's inside |
|---|---|
| `core/` | The sync engine (pure Dart, no UI). |
| `core/bin/run.dart` | Command-line entry point, called by `run.sh` / `run.bat`. |
| `server/` | The HTTP server. It only calls the engine. |
| `app/` | The Flutter iOS app. Uses `core/` as a local package. |
| `tests/` | Test scenarios: `setup.json`, `commands.jsonl`, `expected.jsonl`. |
| `tools/` | Python reference implementation, scenario generator, random differential test. |
| `example_setup.json` | Sample data (users, equipment, supplies, tablets) for demos. |
| `demo.sh`, `demo_ipad.sh`, `demo_iphone.sh` | Start the server, a simulator and the app with one command. |

## Requirements

- Flutter SDK (includes Dart). On macOS: `brew install --cask flutter`
- Xcode with an iOS simulator (Xcode → Settings → Components)
- Python 3.8+ (only for the test tools)

After installing Xcode, run once:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
```

## Running it

### Server

```bash
cd server
dart pub get
dart run bin/server.dart ../example_setup.json 8080
```

When it starts, the server prints the addresses you can use in the app. Every
operation is saved to `server/server_log.jsonl`; delete that file to start from
scratch. If you edit the setup file while the server is running, it reloads the
file on the next request and replays the log with the new values.

The lab manager's PIN in `example_setup.json` is **1234**. To set your own:

```bash
python3 -c "import hashlib; print(hashlib.sha256(b'lab-equipment:YOUR_PIN').hexdigest())"
```

and put the result in `settings.manager_pin_sha256`.

Endpoints: `GET /setup`, `POST /sync`, and `GET /state` (for demos).

### App

One command (starts the server if needed, opens the simulator, installs the app):

```bash
./demo_ipad.sh        # iPad Pro 11-inch
./demo_iphone.sh      # iPhone 18 Pro (in a second terminal, to connect two devices to one server)
```

Or by hand:

```bash
cd app
flutter pub get
flutter run -d <simulator or device>
```

- On first launch, enter the server address and pick which tablet this is (T1, T2, T3).
- In the simulator the address is `http://localhost:8080`; on a real phone, use your Mac's local IP.
- The simulator has no camera, so the QR box switches to manual entry. Type a code or tap one of the demo codes, then press Save.
- Test panel (🧪): override the network type and battery level, set the tablet's clock ahead,
  lose the next sync response, crash the app while saving, show the demo QR codes, or delete
  the device's local data.

### Command line

The engine can also run a whole scenario from files, with the server and all
tablets simulated inside one program:

```bash
./run.sh setup.json commands.jsonl > results.jsonl     # macOS / Linux
run.bat setup.json commands.jsonl > results.jsonl      # Windows
```

For a faster start, build a native binary once (the scripts use it if present):

```bash
cd core && mkdir -p build && dart compile exe bin/run.dart -o build/run
```

## Tests

```bash
python3 tests/compare.py               # runs every scenario and compares field by field
python3 tools/random_test.py 300       # 300 random scenarios: Dart engine vs. Python reference
python3 tools/generate_scenarios.py    # regenerates the expected results of the scenarios
```

## Try the conflict demo

1. Start the server, and run the app on two devices (T1 and T2).
2. Set both to **offline** (test panel → Network: None, or turn off Wi-Fi on a real phone).
3. On T1, check out the Jetson Nano (`EQP-RP6-16`) to Alice.
4. A minute later, on T2, check out the same board to Daniel.
5. Bring both online and sync. Both checkouts are recorded. The board shows as
   with **Daniel** (the latest checkout), and both tablets show
   "1 new thing to check": the board was checked out twice without a return.
6. Open the Log tab, tap **Unlock**, enter the PIN (`1234`), and either
   **Confirm** ("yes, Daniel has it") or **Fix** (pick who really has it).
   After the next sync, the flag is gone on every tablet.

## Security and known limitations

This is built for a lab's own Wi-Fi and is **not hardened**. These are the
gaps I know about, roughly from most to least serious:

- **Tablets are not authenticated.** The server only checks that the device
  name in a request (`T1`, `T2`, …) exists in the setup. Anyone who can reach
  the server can send operations as any tablet, including `RESOLVE`
  operations, which are meant to be manager-only.
- **The manager PIN is only checked on the tablet.** The server never sees it.
  Its hash is part of the setup that `GET /setup` gives to anyone, and a
  4-digit PIN hashed with plain SHA-256 can be found by trying all 10,000
  options in well under a second. The PIN keeps a passer-by away from the
  tablet screen, nothing more.
- **No encryption in transit.** The app talks to the server over plain HTTP,
  so anyone on the same network can read names and who has what, and change
  requests on the way.
- **Everything is readable without logging in.** `GET /state` returns the full
  history.
- **One slow client can stall the server.** Requests are handled one at a
  time, and there is no limit on request size or time.
- **Tablet data is stored unencrypted** in the app's local database.
- **Backdated records are accepted.** An operation's time can be in the past,
  because offline records really are old. Only times *ahead* of the server
  are capped and flagged, so a malicious tablet could insert records into the
  past.

How I would close them:

1. Serve over HTTPS and have the app accept only the lab server's certificate.
2. Give each tablet its own secret during setup, and have the server reject
   any sync that isn't signed with that tablet's key.
3. Move manager actions to the server: the manager signs in with a real
   password, stored with a slow hash such as Argon2 and with limited attempts,
   and the server only accepts a `RESOLVE` that carries a valid manager token.
   Stop sending the PIN hash to tablets.
4. Require authentication for `/state`, limit request size and time, and
   handle requests concurrently.
5. Encrypt the local database with a key from the device's keychain.

## Project history

- **v1** (git tag [`v1`](../../tree/v1)): every device and the server reached the
  same result by replaying operations in a logical-clock order, and an operation
  could be **rejected after the fact** if an earlier one arrived late.
- **v2** (current): it turned out that rejecting a record after the fact makes the
  system disagree with reality — the board is already in someone's hands. v2 orders
  operations by real time with a hybrid logical clock, never rejects a saved
  operation, turns inconsistencies into flags for the lab manager, and keeps the
  server's log on disk. The reasoning is in [SPEC.md](SPEC.md#10-history).
