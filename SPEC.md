# Spec — what I wanted this project to do

This file explains the goal of the project, the technologies I chose, and the
exact rules the system follows. The code in `core/` implements these rules,
and the scenarios in `tests/` check them.

## 1. The problem

University labs lend out equipment (development boards, VR headsets, single-board
computers) and hand out supplies (filament, SD cards, jumper wires). Each lab has
a tablet that records these operations by scanning the QR code on the equipment.

The environment is not friendly:

- The connection often drops, especially in basement labs.
- Some tablets are on limited mobile data, so they should not send everything at once.
- When the battery is low, network use should be postponed.
- The operating system can close the app at any moment, even in the middle of a save.
- Two tablets that are both offline can lend the same item to two different people.
- A tablet's clock can simply be wrong.

## 2. Goals

- Work fully offline after the first setup.
- Never lose an operation and never record one twice, even with crashes and lost responses.
- **Record what really happened.** A tablet records events that have already
  happened in the real world; the system must never reject them after the fact.
- Compute the same inventory and the same list of problems on every device and the server.
- When the records don't add up, **show it to a person** in plain words instead
  of silently picking a winner.
- Keep all business rules in one place, shared by every part of the system.
- Take no values from the code: limits, thresholds and wait times all come from a setup file.

## 3. Technologies I chose

| Choice | Why |
|---|---|
| **Dart** for everything | One sync engine runs in the command-line tool, the server and the app. The rules are written once. |
| **Flutter** for the app | Native-feeling iOS app for both iPad and iPhone from one code base. |
| **SQLite** (`sqflite`) | Real transactions: a half-finished write is rolled back automatically. |
| `dart:io` HTTP server | Tiny, no framework needed; it only forwards requests to the engine and appends to a log file. |
| `mobile_scanner` | Camera QR scanning. |
| `connectivity_plus`, `battery_plus` | Reading the real network type and battery level. |
| `crypto` | Checking the lab manager's PIN against a hash, so the PIN itself is never stored. |
| **Python** (tests only) | An independent second implementation of the rules, to compare against the Dart engine on random scenarios. |

## 4. Parts of the system

- **Sync engine** (`core/`): pure Dart, no UI. Holds every rule below.
- **Server** (`server/`): keeps the server log, saves it to a file, and answers sync requests by calling the engine.
- **Mobile app** (`app/`): scans QR codes, stores data in SQLite, shows status and problems, syncs.
- **Command-line runner** (`run.sh` / `run.bat`): runs a scenario file with the server and all tablets simulated in one program. Used for testing.

## 5. Data

### Setup file

```json
{
  "settings": {
    "battery_threshold": 20,
    "mobile_batch": 2,
    "initial_backoff_s": 5,
    "max_backoff_s": 40,
    "max_clock_skew_s": 300,
    "manager_pin_sha256": "<sha256 of 'lab-equipment:' + PIN>"
  },
  "roles":    { "STUDENT": { "max_equipment": 2 }, "RESEARCHER": { "max_equipment": 4 } },
  "users":    [ { "id": "u1", "name": "Alice Carter", "role": "STUDENT" } ],
  "equipment":[ { "id": "E1", "name": "STM32 development board" } ],
  "supplies": [ { "id": "M1", "name": "PLA filament spool", "stock": 2 } ],
  "devices":  [ { "id": "T1", "number": 1, "name": "Embedded systems lab tablet" } ]
}
```

`max_clock_skew_s` defaults to 300. Without `manager_pin_sha256`, nobody can resolve flags.

### Operations

| Type | Meaning | Fields |
|---|---|---|
| `CHECKOUT` | Lend a piece of equipment to a user | `equipment`, `user` |
| `RETURN` | Get a piece of equipment back | `equipment` |
| `CONSUME` | Use some of a supply | `supply`, `quantity` |
| `RESTOCK` | Add to a supply | `supply`, `quantity` |
| `RECOUNT` | Set a supply to a counted number | `supply`, `quantity` (may be 0) |
| `RESOLVE` | Mark a flag as handled, optionally with a correction | `ref`, and optionally `equipment` + `user`, or `supply` + `quantity` |

Every operation also has `op_id`, `device`, `at` and `seq` (Rule 2). The server
adds `received_at` when it first stores it.

## 6. The rules

### Rule 1 — Operation ids

Each device numbers its own operations: `<device>-<counter>`, starting at 1
(`T1-1`, `T1-2`, ...). The counter only goes up when an operation is actually saved.

An id must never be used twice: the server would take the second operation for a
duplicate and drop it. So after every sync, the counter is raised to the highest
number this device has in the server log, and the app syncs once right after
setup. A tablet whose local data was deleted continues from `T1-7`, not `T1-1`.

### Rule 2 — Hybrid logical clock

Every operation gets a timestamp `(at, seq)`: `at` is the device's wall clock in
milliseconds, `seq` a small counter. With the device's last timestamp `(L, s)`
and its wall clock `now`:

```
if now > L:  (at, seq) = (now, 0)
else:        (at, seq) = (L, s + 1)
```

So one device's timestamps always go up, even if its wall clock jumps back.
After a sync, the device's timestamp becomes the largest one it has seen in the
log (using the order time of Rule 3).

### Rule 3 — Total order, and wrong clocks

The **order time** of an operation is `min(at, received_at)`: it can never be
later than the moment the server first saw it. Operations are sorted by order
time, then by `(at, seq)`, then by device number.

- Tablets that were offline are not affected: their `at` is in the past.
- A tablet whose clock is ahead cannot jump ahead of everyone, and cannot drag
  other devices' clocks forward.
- If `at − received_at > max_clock_skew_s`, the operation gets a `CLOCK_AHEAD` flag.
- After a sync, if a device's own clock is more than `max_clock_skew_s` ahead of
  the server's time (sent in the response), the device pulls its clock back to the
  log. A fixed wall clock then takes effect right away.

### Rule 4 — Checks when saving

Checked in this order; the first one that fails decides:

1. `DEVICE_OFF` — the app is closed.
2. `INVALID_VALUE` — `quantity` must be a whole number ≥ 1 (≥ 0 for `RECOUNT` and
   for a `RESOLVE` correction).
3. `INVALID_QR` — for `CHECKOUT` / `RETURN` (Rule 9).
4. Against the tablet's local view (Rule 6):
   - `NOT_FOUND` — unknown equipment, user, supply, or (for `RESOLVE`) a flag that is not open.
   - `LIMIT_EXCEEDED` — the user would hold more than their role allows. This is a
     lab rule, so it **blocks** the save.
   - **Warnings**: `ALREADY_ON_LOAN`, `NOT_ON_LOAN`, `INSUFFICIENT_STOCK`. The tablet
     may be out of date and the person holding the item may know better, so the
     app asks "Save anyway?". If they say yes, the operation is saved.

### Rule 5 — Replay without rejections

The inventory is never stored as a fact. It is computed by starting from the setup
file and applying **every** operation in total order. Nothing is skipped. When
something doesn't add up, a **flag** is raised:

| Operation | Effect | Flag |
|---|---|---|
| `CHECKOUT` | holder = user (the latest checkout is who has it now) | `DOUBLE_CHECKOUT` if someone else already had it; `OVER_LIMIT` if the user now holds more than allowed |
| `RETURN` | holder = nobody | `RETURN_NOT_ON_LOAN` if nobody had it |
| `CONSUME` | stock − quantity | `NEGATIVE_STOCK` if the stock goes below zero |
| `RESTOCK` | stock + quantity | — |
| `RECOUNT` | stock = quantity | — |
| `RESOLVE` | applies its correction, if any | — (a correction is the manager's word) |

A flag's id is `<op_id>/<kind>`, for example `T1-4/DOUBLE_CHECKOUT`. Because flags
come from the replay, every device and the server see the same flags.

### Rule 6 — Local view

A device knows its **known log** (the server log as of its last sync) and its
**pending** operations (saved locally, not yet sent). Its local view is both
replayed together. New operations are checked against this view and saved as
pending ("Local" in the app).

### Rule 7 — Sync

1. The device picks what to send: on `WIFI`, every pending operation; on
   `MOBILE`, only the first `mobile_batch` of them, in order.
2. The server stores each operation it has not seen before with `received_at`, and
   counts the rest as duplicates. **A stored operation is never rejected or removed.**
3. The server replays the whole log and answers with the counts, the whole log,
   each operation's result (`RECORDED` or `DUPLICATE`), the open flags and its own time.
4. The device removes the sent operations from its pending list, replaces its known
   log, updates its clock (Rules 2–3), resets its error count, and reports which flags
   are new to it and which it knew as open but are not open any more.

### Rule 8 — Resolving flags

Only the **lab manager** can resolve flags. The app asks for the manager's PIN and
checks it against `manager_pin_sha256` from the setup file. It locks again on its
own two minutes after the last manager action, when the app goes to the background,
and when the app closes. (This keeps people from clicking flags away by accident. It is not
strong security: a short PIN can be guessed from its hash.)

- **Confirm**: a `RESOLVE` operation that only references the flag ("yes, Alice has it").
- **Fix**: a `RESOLVE` operation that also carries the correction: who really holds the
  equipment (or nobody), or the counted stock. The correction is applied at that point
  in the order and raises no new flags.

Resolving is an operation like any other: it works offline and syncs later.

### Rule 9 — QR codes

A QR code looks like `EQP-<equipment id>-<check digits>`. The id is letters and
digits; the check digits are the sum of the id's ASCII codes modulo 100, written
with two digits (`EQP-E1-18`). A wrong format or wrong check digits give
`INVALID_QR`. A well-formed code for an unknown id gives `NOT_FOUND`.

### Rule 10 — Network errors and backoff

`NO_CONNECTION` (the server can't be reached) and `RESPONSE_LOST` (the server got
the request but the answer never arrived) are **network errors**. After each one:

```
errors = errors + 1
next_retry = now + min(initial_backoff_s × 2^(errors − 1), max_backoff_s)
```

Trying again before `next_retry` gives `RETRY_TOO_EARLY`. If the battery is below
`battery_threshold`, the sync is postponed with `LOW_BATTERY`; this is not a
network error. Sync checks run in this order: `DEVICE_OFF` → `RETRY_TOO_EARLY` →
`NO_CONNECTION` → `LOW_BATTERY`. A successful sync resets the error count.

### Rule 11 — App lifecycle

The operating system can close the app at any time.

- **Kept** (in the database): the clock, the counter, the pending operations and the known log.
- **Reset** (memory only): the network error count, the next retry time and the manager unlock.
  A reopened app may try to sync right away.
- If the app is killed while saving an operation, **nothing** is saved
  (`APP_TERMINATED`): the operation, the clock and the counter are written in one
  atomic transaction.

### Rule 12 — The server keeps its data

The server appends every new operation to a log file (one JSON object per line) and
flushes it **before** it answers. On start it loads the file again, so a restart
loses nothing. A half-written last line (a crash while writing) is skipped; that
operation is still pending on its tablet and will simply be sent again.

## 7. What the app shows

- **QR scanning** with the camera, plus manual entry for devices without one.
- A **status bar** on every screen: network type, battery level, pending operations,
  open flags, and a sync button with a retry countdown.
- **Automatic sync**: after a network error at the computed retry time, when the
  connection comes back, when the battery rises above the threshold, and when the
  app is reopened with pending operations.
- Times as people read them: "14:32 · Lab tablet 1", never raw clock values.
- **Save anyway** for warnings, with a short explanation.
- A **Needs attention** list: each open flag in plain words, e.g. "Raspberry Pi 5 was
  checked out to Clara Hughes (10:00 · Basement lab tablet) and then to Alice Carter
  (14:00 · Lab tablet 1) without being returned. It now shows as with Alice Carter."
  with **Confirm** and **Fix** for the manager.
- Colors: **amber** for local, **green** for synced, **red** for things to check.
- A **test panel** to override the network type and battery level, shift the tablet's
  clock, lose the next sync response, crash the app during the next save, show demo
  QR codes, reload the setup data and delete the device's local data.

## 8. Command-line format

The command-line runner reads a setup file and a commands file (one JSON object
per line) and writes one result line per command. It exists so the rules can be
tested without a phone.

| Command | Fields | Notes |
|---|---|---|
| `operation` | `device`, `type`, `qr` / `user` / `supply` / `quantity` / `ref` / `equipment`, optional `force`, `crash` | `force: true` is "Save anyway"; `crash: true` simulates being killed while saving. |
| `sync` | `device`, optional `lose_response` | `lose_response: true` drops the server's answer. |
| `device_state` | `device`, optional `network` (`WIFI` / `MOBILE` / `NONE`), `battery`, `clock_offset_s` | `clock_offset_s` makes the tablet's wall clock wrong. |
| `close` / `open` | `device` | App lifecycle. |
| `reset` | `device` | Deletes the device's local data, like the test panel button. |
| `time` | `seconds` | Simulated time: the server's clock and every tablet's wall clock. Going backwards gives `TIME_BACKWARDS`. |
| `query` | `target` (`SERVER` or a device id) | Inventory and flags, plus the log or pending list. |

Every result line has `line`, `command` and `status`: `OK`, `REJECTED` (with a
`code`), or `WARNING` (with a `code`; nothing was saved). A saved operation adds
`op_id`, `at` and `seq`; a successful sync adds `sent`, `duplicates`, `received`,
`clock`, `remaining`, `results`, `flags_opened` and `flags_closed`. An unknown device
gives `NOT_FOUND`.

## 9. How I tested it

- **9 hand-written scenarios** in `tests/`, each aimed at one area: basic checks and
  their order, limits and warnings, conflicting checkouts and resolving them, stock
  races and recounts, backoff, mobile batches and lost responses, app lifecycle, the
  hybrid clock and wrong clocks, and a full day in the lab with everything mixed together.
- **Differential testing**: `tools/random_test.py` generates random scenarios and
  compares the Dart engine with an independent Python implementation, line by line.
- **Manual tests** on an iPad simulator and a real iPhone.

## 10. History

The first version (git tag `v1`) used a plain logical clock and could **reject an
operation after the fact**: if an operation with a smaller clock arrived later, an
operation that had already been accepted was rolled back. Every device agreed on the
result, which was the goal at the time, but the records could disagree with reality:
the board was already in someone's hands, the filament already used. Version 2 keeps
everything that made v1 reliable, orders operations by real time, never rejects a
saved operation, and turns inconsistencies into flags for a person to check.
