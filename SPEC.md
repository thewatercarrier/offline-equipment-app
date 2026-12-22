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

I wanted a system where every tablet keeps working offline, and where, after
syncing, **the server and every tablet make the same decision** about which
operation is valid — without any manual fixing.

## 2. Goals

- Work fully offline after the first setup.
- Never lose an operation and never record one twice, even with crashes and lost responses.
- Resolve conflicts the same way everywhere (deterministic).
- Keep all business rules in one place, shared by every part of the system.
- Make the difference between "saved locally", "accepted by the server" and
  "rejected / rolled back" obvious in the UI.
- Take no values from the code: limits, thresholds and wait times all come from a setup file.

## 3. Technologies I chose

| Choice | Why |
|---|---|
| **Dart** for everything | One sync engine runs in the command-line tool, the server and the app. The rules are written once. |
| **Flutter** for the app | Native-feeling iOS app for both iPad and iPhone from one code base. |
| **SQLite** (`sqflite`) | Real transactions: a half-finished write is rolled back automatically. |
| `dart:io` HTTP server | Tiny, no framework needed; it only forwards requests to the engine. |
| `mobile_scanner` | Camera QR scanning. |
| `connectivity_plus`, `battery_plus` | Reading the real network type and battery level. |
| **Python** (tests only) | An independent second implementation of the rules, to compare against the Dart engine on random scenarios. |

## 4. Parts of the system

- **Sync engine** (`core/`): pure Dart, no UI. Holds every rule below.
- **Server** (`server/`): keeps the server log in memory and answers sync requests by calling the engine.
- **Mobile app** (`app/`): scans QR codes, stores data in SQLite, shows status, syncs.
- **Command-line runner** (`run.sh` / `run.bat`): runs a scenario file with the server and all tablets simulated in one program. Used for testing.

## 5. Data

### Setup file

Everything the system needs to know comes from one JSON file:

```json
{
  "settings": {
    "battery_threshold": 20,
    "mobile_batch": 2,
    "initial_backoff_s": 5,
    "max_backoff_s": 40
  },
  "roles":    { "STUDENT": { "max_equipment": 2 }, "RESEARCHER": { "max_equipment": 4 } },
  "users":    [ { "id": "u1", "name": "Alice Carter", "role": "STUDENT" } ],
  "equipment":[ { "id": "E1", "name": "STM32 development board" } ],
  "supplies": [ { "id": "M1", "name": "PLA filament spool", "stock": 2 } ],
  "devices":  [ { "id": "T1", "number": 1, "name": "Embedded systems lab tablet" } ]
}
```

### Operations

There are four operation types:

| Type | Meaning | Fields |
|---|---|---|
| `CHECKOUT` | Lend a piece of equipment to a user | `equipment`, `user` |
| `RETURN` | Get a piece of equipment back | `equipment` |
| `CONSUME` | Use some of a supply | `supply`, `quantity` |
| `RESTOCK` | Add to a supply | `supply`, `quantity` |

Every operation also has `op_id`, `device` and `clock`.

## 6. The rules

### Rule 1 — Operation ids

Each device numbers its own operations: `<device>-<counter>`, starting at 1
(`T1-1`, `T1-2`, ...). The counter only goes up when an operation is actually saved.

### Rule 2 — Logical clock

Each device keeps a logical clock (a Lamport clock), starting at 0.

- A new operation gets `clock = device clock + 1`, and the device clock becomes that value.
- After a successful sync, `device clock = max(device clock, largest clock in the server log)`.

### Rule 3 — Total order

All operations are sorted the same way everywhere: by `clock`, and on a tie by
the device's `number`. Wall-clock time and the order in which operations reach
the server are never used.

### Rule 4 — Validating an operation

An operation is checked against the current inventory. The first failing check
gives the rejection code, and a rejected operation changes nothing.

- `CHECKOUT`: the equipment and the user must exist (`NOT_FOUND`); the equipment must
  be available (`ALREADY_ON_LOAN`); the user must hold fewer items than their
  role's `max_equipment` (`LIMIT_EXCEEDED`).
- `RETURN`: the equipment must exist (`NOT_FOUND`) and be on loan (`NOT_ON_LOAN`).
- `CONSUME`: the supply must exist (`NOT_FOUND`) and have enough stock (`INSUFFICIENT_STOCK`).
- `RESTOCK`: the supply must exist (`NOT_FOUND`).

### Rule 5 — Replay

The inventory is never stored as a fact. It is always computed by starting from
the setup file and applying every operation in total order (Rule 3) with
Rule 4. If an operation with a smaller clock arrives late, it slots into the
middle of the order and can change the result of later operations. An
operation that was accepted before and is rejected now is a **rolled-back
operation**.

### Rule 6 — Local view

A device knows two lists: the **known log** (the server log as of its last
sync) and its **pending** operations (saved locally, not yet sent). Its local
view is both lists replayed together. New operations are validated against
this view and are saved as pending ("Local" in the app).

### Rule 7 — Sync

1. The device picks what to send: on `WIFI`, every pending operation; on
   `MOBILE`, only the first `mobile_batch` of them, in order.
2. The server adds each operation to its log. An `op_id` already in the log is
   counted as a **duplicate** and not added again.
3. The server replays the whole log and answers with: how many were added
   (`sent`) and how many were duplicates (`duplicates`), the whole log with each
   operation's status, the result of every operation in the request
   (`results`), and the operations that were already in the log and whose
   status changed (`changed`).
4. The device removes the sent operations from its pending list, replaces its
   known log with the server log, updates its clock (Rule 2) and resets its
   error count.

### Rule 8 — Network errors and backoff

`NO_CONNECTION` (the server can't be reached) and `RESPONSE_LOST` (the server got
the request but the answer never arrived) are **network errors**. After each one:

```
errors = errors + 1
next_retry = now + min(initial_backoff_s × 2^(errors − 1), max_backoff_s)
```

Trying again before `next_retry` gives `RETRY_TOO_EARLY`. If the battery is below
`battery_threshold`, the sync is postponed with `LOW_BATTERY`; this is not a
network error. A successful sync resets the error count.

### Rule 9 — QR codes

A QR code looks like `EQP-<equipment id>-<check digits>`. The id is letters and
digits; the check digits are the sum of the id's ASCII codes modulo 100, written
with two digits (`EQP-E1-18`). A wrong format or wrong check digits give
`INVALID_QR`. A well-formed code for an unknown id gives `NOT_FOUND` (Rule 4).

### Rule 10 — App lifecycle

The operating system can close the app at any time.

- **Kept** when the app closes (in the database): the clock, the counter, the
  pending operations and the known log.
- **Reset** when the app closes (memory only): the network error count and the
  next retry time. A reopened app may try to sync right away.
- If the app is killed while saving an operation, **nothing** is saved
  (`APP_TERMINATED`): the operation, the clock and the counter are written in one
  atomic transaction.
- While the app is closed, every operation or sync gives `DEVICE_OFF`.

### Rule 11 — Order of checks

- Recording an operation: `DEVICE_OFF` → `INVALID_VALUE` (for `CONSUME` / `RESTOCK`,
  `quantity` must be a whole number ≥ 1) → `INVALID_QR` (for `CHECKOUT` / `RETURN`) →
  Rule 4 on the local view.
- Syncing: `DEVICE_OFF` → `RETRY_TOO_EARLY` → `NO_CONNECTION` → `LOW_BATTERY`.

## 7. What the app must show

- **QR scanning** with the camera, plus manual entry for devices without one.
- A **status bar** on every screen: network type, battery level, number of
  pending operations, and a sync button with a retry countdown.
- **Automatic sync**: after a network error at the computed retry time, when the
  connection comes back, when the battery rises above the threshold, and when
  the app is reopened with pending operations.
- Clear status colors: **amber** for local, **green** for accepted, **red** for
  rejected or rolled back. Rolled-back operations get their own warning card on
  both devices involved.
- A **test panel** to override the network type and battery level, lose the next
  sync response, crash the app during the next save, show demo QR codes, reload
  the setup data and delete the device's local data.

## 8. Command-line format

The command-line runner reads a setup file and a commands file (one JSON object
per line) and writes one result line per command. It exists so the rules can be
tested without a phone.

| Command | Fields | Notes |
|---|---|---|
| `operation` | `device`, `type`, `qr` / `user` / `supply` / `quantity`, optional `crash` | `crash: true` simulates being killed while saving. |
| `sync` | `device`, optional `lose_response` | `lose_response: true` drops the server's answer. |
| `device_state` | `device`, optional `network` (`WIFI` / `MOBILE` / `NONE`), `battery` | |
| `close` / `open` | `device` | App lifecycle. |
| `time` | `seconds` | Simulated time; going backwards gives `TIME_BACKWARDS`. |
| `query` | `target` (`SERVER` or a device id) | Returns the inventory (and log or pending list). |

Every result line has `line`, `command` and `status` (`OK` or `REJECTED` with a
`code`). A successful operation adds `op_id` and `clock`; a successful sync adds
`sent`, `duplicates`, `received`, `clock`, `remaining`, `results` and `changed`.
An unknown device gives `NOT_FOUND`.

## 9. How I tested it

- **9 hand-written scenarios** in `tests/`. Eight are each aimed at one area:
  basic checks and check order, limits and returns, rollback chains, stock
  races, backoff, mobile batches and lost responses, app lifecycle, total order
  and clocks. The ninth, `09_full_day`, follows a whole day in the lab with
  all of these mixed together: an offline basement tablet, a conflicting
  checkout that gets rolled back, a low battery, a lost response and a crash
  while saving.
- **Differential testing**: `tools/random_test.py` generates random scenarios and
  compares the Dart engine with an independent Python implementation, line by line.
- **Manual tests** on an iPad simulator and a real iPhone: offline saves, closing
  the app with pending operations, conflicting checkouts from two devices.
