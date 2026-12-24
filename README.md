# powr

Shows how much power is going in and out of each USB-C / MagSafe port on a MacBook.
There's a Mac app and a terminal version.

```
╭─ USB-C 1 ─── ▼ ─╮ ╭─ USB-C 2 ─── · ─╮ ╭─ USB-C 3 ─── · ─╮ ╭─ MagSafe ─── · ─╮
│ 18.24 W   Input │ │ — Not connected │ │ — Not connected │ │ — Not connected │
│ █████████████▋░ │ │ ░░░░░░░░░░░░░░░ │ │ ░░░░░░░░░░░░░░░ │ │ ░░░░░░░░░░░░░░░ │
│ 11.61 V 1.571 A │ │                 │ │                 │ │                 │
│ Max 20 W    91% │ │                 │ │                 │ │                 │
╰─────────────────╯ ╰─────────────────╯ ╰─────────────────╯ ╰─────────────────╯
```

## Terminal

```bash
./cli/build.sh
./build/powr
```

`q` quits. `--once` prints once, `--json` prints JSON.

To run it from anywhere:

```bash
sudo ln -sf "$PWD/build/powr" /usr/local/bin/powr
```

## App

Open `powrport.xcodeproj` and run.

## Notes

Only tested on a 14" M4 Pro (Mac16,8). It reads undocumented SMC keys, so ports may be mixed up or missing on other models.

If two chargers are plugged in, the Mac only uses one. The other shows as Standby.
