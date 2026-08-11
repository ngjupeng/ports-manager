# Ports Manager

A macOS menu bar app that shows every dev server running on your Mac: which project, which port, how long it has been up, when you first ran it, and a one-click way to kill it.

Built for the situation where you have a dozen projects on the same stack, something is already on the port you wanted, and you have no idea which of them it is.

![Ports Manager menu](docs/menu.png)

Native Swift and AppKit. No runtime dependencies, no dock icon, no background daemon, about 700 lines.

## Install

Requires macOS 13+ and `swiftc` (comes with Xcode or the Command Line Tools; run `xcode-select --install` if you do not have it).

```bash
git clone https://github.com/ngjupeng/ports-manager.git
cd ports-manager
./build.sh --install
```

That compiles the app, ad-hoc signs it, copies it to `/Applications`, and launches it. Look for the server rack icon in your menu bar with a count next to it.

## Install with an AI

Paste this into Claude Code, or any coding agent with shell access, and it will do the whole thing including verifying the result:

```
Install "Ports Manager", a macOS menu bar app that lists every dev server
running on my Mac: https://github.com/ngjupeng/ports-manager

Steps:

1. Check prerequisites. macOS 13 or later, and `swiftc --version` must work.
   If swiftc is missing, tell me to run `xcode-select --install` and stop there.

2. Clone the repo to ~/dev/ports-manager and run `./build.sh --install`.
   This compiles a .app bundle, ad-hoc signs it, copies it to /Applications,
   and launches it.

3. Verify it is running with `pgrep -lx PortsManager`, which should print a PID.
   Then tell me to look for the server rack icon in my menu bar.

4. Show me what it detected, without making me open the menu. Build the debug
   renderer, which draws the real menu rows to a PNG, and open it:

     swiftc -O -framework AppKit -framework ServiceManagement \
       -o .debug/render Sources/Shell.swift Sources/Scanner.swift \
       Sources/HistoryStore.swift Sources/HTTPProbe.swift \
       Sources/RowFormatter.swift .debug/main.swift
     ./.debug/render /tmp/ports.png && open /tmp/ports.png

   Do NOT use Sources/*.swift in that command. The app's main.swift and the
   renderer's main.swift collide and the build will fail.

   You cannot see the PNG yourself, so `open` it for me rather than describing it.

5. Ask me whether every dev server I expect is in the list. If one is missing it
   failed the classifier, not the scan. Read Sources/Scanner.swift and adjust
   `denyCommands`, `denySubstrings` or `serviceMarkers`, then rebuild. A process
   is a Project when its working directory is inside $HOME, excluding ~/Library,
   ~/Applications, ~/.Trash and ~/.cache, and its name is not on a deny list.
   Known daemons like Postgres and Redis appear under Services.

Constraints:
- macOS only. No sudo, no permission prompts, nothing installed as a daemon.
- It never scans the network. It reads kernel state via lsof and ps.
- Do not enable launch-at-login for me. There is a toggle in the app's menu.
- Do not commit anything or push to any remote.
```

## How it works

Nothing is probed on the network. Every 6 seconds it runs three cheap read-only commands and joins them on PID:

| Command | Gives |
|---|---|
| `lsof -nP -iTCP -sTCP:LISTEN -u $UID -F pcn` | listening ports and process name |
| `ps -o pid=,lstart=,command=` | start time and full argv |
| `lsof -a -p <pids> -d cwd -F pn` | each process's working directory |

The working directory is what identifies the project. System daemons run with `cwd = /`, your dev servers run from the project folder, so a single question separates them. The project name comes from the nearest ancestor holding `.git`, falling back to a manifest (`package.json`, `Cargo.toml`, `go.mod`, `pyproject.toml`, `foundry.toml`, `Anchor.toml`, and others), falling back to the directory name. A manifest is used for naming, not for qualifying, so servers run from a loose script folder still show up.

Rows fall into three buckets:

- **Projects**: working directory inside `$HOME`, excluding `~/Library`, `~/Applications`, `~/.Trash`, `~/.cache`, and not on the deny list of browser, editor and Electron helpers.
- **Services**: known infrastructure daemons matched by name, such as Postgres, MySQL, Mongo, Redis, Kafka, nginx, Caddy, cloudflared, ngrok, Docker, MinIO, Ollama, anvil, geth. These run with `cwd = /` so the project rule rejects them, and they would otherwise be buried.
- **Other**: everything else, hidden unless *Show all listeners* is on.

### The status dot

Holding a port does not make something a web server. `adb`, Postgres and mDNS all listen on ports that will never answer a browser.

Each port gets one `HEAD /` probe, cached per `pid:port`, so a long-lived process is probed once and a restarted one is probed again. A filled green dot means it answered; a hollow dot means a browser will only ever show "cannot connect", and the submenu omits the link rather than offering one that fails. Ports whose protocol is known up front (5037 adb, 5353 mDNS, 5432 Postgres, 6379 Redis, and so on) are never poked, because speaking HTTP at a database just makes it log an error.

The probe tries both `127.0.0.1` and `[::1]`. Vite and Next frequently bind IPv6-only, and a v4-only probe reports them as dead.

### First-run history

A PID only knows about its current run, so first-run dates are persisted to `~/Library/Application Support/PortsManager/history.json`, keyed by project path and seeded from each process's real start time. Delete that file to reset.

## Each row's submenu

Open the served URL, reveal the project in Finder, copy the PID, and see the full command line, every port, bind scope, exact start time and first run. Then **Stop process** (SIGTERM, escalating to SIGKILL after 3 seconds) or **Force kill**.

## Limits

- **TCP listeners only.** UDP-only services and jobs with no port are invisible.
- **Your processes only.** Root-owned and other users' listeners need elevated privileges to inspect, so they do not appear.
- **Mobile apps are not visible**, but their dev-side tooling is. You see the Metro bundler and `adb`, not the app running on a simulator or device.
- **Ad-hoc signed**, so it runs on the Mac that built it. Gatekeeper rejects it elsewhere without a Developer ID and notarization.
- **Not App Store material.** The sandbox forbids spawning `lsof`, inspecting foreign processes, and signalling them, and no entitlement grants those.

## Development

```
Sources/
  main.swift          entry point, accessory activation policy
  AppDelegate.swift   status item, menu construction, actions
  RowFormatter.swift  row layout: columns, status dot, legend
  Scanner.swift       lsof/ps parsing, project attribution, process control
  HTTPProbe.swift     dual-stack HEAD probe, cached per pid:port
  HistoryStore.swift  first-run persistence
  Shell.swift         subprocess helper with timeout
build.sh              compiles, bundles, ad-hoc signs, optionally installs
.debug/               offscreen renderers for verifying UI without screenshots
```

`.debug` draws real menu rows, icon candidates and weight sweeps straight to PNG using the same `RowFormatter` the app uses. This is how the UI gets checked without granting Screen Recording to a terminal, and it has caught more layout bugs than reading the code ever did.

```bash
# the menu, with your live data
./.debug/render out.png && open out.png

# the menu, with synthetic data, safe to publish
./.debug/render out.png --demo

# compare menu bar icon candidates at true size
./.debug/icons out.png && open out.png

# compare one symbol across weights and sizes
./.debug/weights out.png server.rack && open out.png
```

Filters live at the top of `Sources/Scanner.swift`: `denyCommands`, `denySubstrings`, `serviceMarkers`, `manifests`. Column positions live in `RowFormatter.Column`.

## Uninstall

```bash
pkill -x PortsManager
rm -rf /Applications/PortsManager.app
rm -rf ~/Library/Application\ Support/PortsManager
```

## License

MIT
