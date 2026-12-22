# Lab Equipment — an offline-first equipment app

A small system for lending lab equipment and handing out supplies, built to
keep working **without an internet connection**.

Every lab has a tablet. Someone scans the QR code on a device (say, a
Raspberry Pi) and the tablet records "Alice took it". If the tablet is offline,
it keeps the record and sends it to the server later. When two offline tablets
make conflicting choices (for example, both lend the same board to two different
people), every tablet and the server end up agreeing on the same answer, and the
app clearly shows which operation lost.

The full list of rules is in [SPEC.md](SPEC.md).

## How it works, in short

1. Every operation gets an id (`T1-3` = the 3rd operation on tablet T1) and a
   **logical clock** number.
2. Operations are put in **one fixed order**: smaller clock first; on a tie,
   the smaller device number first. Real time and arrival order are ignored.
3. The current state (who holds what, how much stock is left) is never stored
   as a fact. It is **recomputed from scratch** by replaying all operations in
   that order. Since everyone uses the same order and the same rules, everyone
   gets the same result.
4. A tablet saves new operations locally and syncs them when it can. If the
   network fails, it waits a bit longer after each failure before trying again.

## Technologies

| What | Used for |
|---|---|
| **Dart** | All of the logic. One engine is shared by the command-line tool, the server and the app, so the rules exist in exactly one place. |
| **Flutter** | The iOS app (iPad and iPhone). |
| **SQLite** (`sqflite`) | The app's local database. New operations are saved in a single atomic write, so a crash can never leave half a record. |
| `dart:io` | A small HTTP server that keeps the log in memory. |
| `mobile_scanner`, `qr_flutter` | Scanning QR codes with the camera, and showing demo QR codes. |
| `connectivity_plus`, `battery_plus` | Reading the network type and battery level. |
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

When it starts, the server prints the addresses you can use in the app. If you
edit the setup file while the server is running, it reloads the file on the
next request and replays the log with the new values.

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
- Test panel (🧪): override the network type and battery level, lose the next sync response,
  crash the app while saving, show the demo QR codes, or delete the device's local data.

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
2. Sync both devices once, so their clocks are equal.
3. Set both to **offline** (test panel → Network: None, or turn off Wi-Fi on a real phone).
4. On T1, check out the Jetson Nano (`EQP-RP6-16`) to Alice. On T2, check out the same board to Daniel.
5. Bring T2 online and sync: its checkout is **accepted**.
6. Bring T1 online and sync: T1's checkout has the same clock but a smaller
   device number, so it comes first. T1 wins, and T2's checkout is **rolled back**.
   Both devices show a "Rolled-back operations" warning.
