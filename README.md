# Ports Manager

A macOS menu bar app that shows every dev server running on your Mac: which project, which port, CPU, memory, how long it has been up, when you first ran it, and a one-click way to kill it.

Built for the situation where you have a dozen projects on the same stack, something is already on the port you wanted, and you have no idea which of them it is.

It also forwards ports from remote machines, so a server running on a VM opens on `localhost` without VS Code Remote, and without a terminal window you have to keep alive.

![Ports Manager menu](docs/menu.png)

Native Swift, SwiftUI and AppKit. No runtime dependencies, no dock icon, no background daemon.

## Install

Requires macOS 13+, Apple Silicon or Intel. It builds from source in about a minute; there is no downloadable `.app`, and that is deliberate. Because you compile it yourself the app carries no quarantine flag and Gatekeeper never blocks it, whereas a prebuilt binary would need a paid Developer ID to open on anyone else's machine.

### Let your coding agent do it

Paste this into Claude Code, or any agent with shell access. It handles the prerequisites, builds, installs, and shows you what was detected:

```
Install "Ports Manager", a macOS menu bar app that lists every dev server
running on my Mac: https://github.com/ngjupeng/ports-manager

Steps:

1. Check prerequisites: macOS 13 or later, and `swiftc --version` must work.
   If swiftc is missing, run `xcode-select --install` for me, tell me to click
   through the installer macOS puts on screen, and wait for me to confirm it
   finished before continuing.

2. Clone the repo somewhere sensible (ask me if unsure, otherwise use the
   current directory) and run `./build.sh --install`.
   This compiles a .app bundle, ad-hoc signs it, copies it to /Applications,
   and launches it.

3. Verify it is running with `pgrep -lx PortsManager`, which should print a PID.
   Then tell me to look for the server rack icon in my menu bar.

4. Show me what it detected, without making me open the panel. Build the debug
   renderer, which draws the real panel to a PNG, and open it:

     swiftc -O -o .debug/render Sources/Shell.swift Sources/Scanner.swift \
       Sources/HistoryStore.swift Sources/HTTPProbe.swift Sources/Model.swift \
       Sources/PanelView.swift Sources/Actions.swift .debug/main.swift
     ./.debug/render /tmp/ports.png && open /tmp/ports.png

   Do NOT use Sources/*.swift in that command. The app's main.swift and the
   renderer's main.swift collide and the build will fail. Sources/AppDelegate.swift
   is also excluded on purpose; the renderer needs no status item.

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

### Or do it yourself

```bash
git clone https://github.com/ngjupeng/ports-manager.git
cd ports-manager
./build.sh --install
```

That compiles a universal binary, ad-hoc signs it, copies it to `/Applications`, and launches it. Look for the server rack icon in your menu bar with a count next to it. If `swiftc` is missing, run `xcode-select --install` first.

## How it works

Nothing is probed on the network. Every 6 seconds it runs three cheap read-only commands and joins them on PID:

| Command | Gives |
|---|---|
| `lsof -nP -iTCP -sTCP:LISTEN -u $UID -F pcn` | listening ports and process name |
| `ps -o pid=,%cpu=,rss=,lstart=,command=` | CPU, memory, start time and full argv |
| `lsof -a -p <pids> -d cwd -F pn` | each process's working directory |

The working directory is what identifies the project. System daemons run with `cwd = /`, your dev servers run from the project folder, so a single question separates them. The project name comes from the nearest ancestor holding `.git`, falling back to a manifest (`package.json`, `Cargo.toml`, `go.mod`, `pyproject.toml`, `foundry.toml`, `Anchor.toml`, and others), falling back to the directory name. A manifest is used for naming, not for qualifying, so servers run from a loose script folder still show up.

Rows fall into three buckets:

- **Projects**: working directory inside `$HOME`, excluding `~/Library`, `~/Applications`, `~/.Trash`, `~/.cache`, and not on the deny list of browser, editor and Electron helpers.
- **Services**: known infrastructure daemons matched by name, such as Postgres, MySQL, Mongo, Redis, Kafka, nginx, Caddy, cloudflared, ngrok, Docker, MinIO, Ollama, anvil, geth. These run with `cwd = /` so the project rule rejects them, and they would otherwise be buried.
- **Other**: everything else, hidden unless *Show all listeners* is on.

A process running out of a hidden directory under `$HOME` is tooling, never a project: that directory is a version or a cache key by construction. A Gradle daemon in `~/.gradle/daemon/9.0.0` would otherwise appear as a project literally named `9.0.0`. Those are routed to Services and named after the tool directory instead.

### Knowing what a browser can open

Holding a port does not make something a web server. `adb`, Postgres and mDNS all listen on ports that will never answer a browser.

Each port gets one `HEAD /` probe, cached per `pid:port`, so a long-lived process is probed once and a restarted one is probed again. A blue globe means it answered and the row offers a link; a terminal glyph means a browser would only ever show "cannot connect", so no link is offered rather than one that fails. Ports whose protocol is known up front (5037 adb, 5353 mDNS, 5432 Postgres, 6379 Redis, and so on) are never poked, because speaking HTTP at a database just makes it log an error.

The probe tries both `127.0.0.1` and `[::1]`. Vite and Next frequently bind IPv6-only, and a v4-only probe reports them as dead.

### CPU and memory

Both come from the same `ps` call as everything else, so the metrics cost no extra process spawns. CPU is `%cpu`, a decaying average over roughly the last minute rather than an instantaneous reading, and it turns orange past 25% so a runaway server is obvious. Memory is `rss`, the resident set size.

Both are measured for **the process holding the port only**, not its children. A dev server that forks workers will under-report next to Activity Monitor.

### First-run history

A PID only knows about its current run, so first-run dates are persisted to `~/Library/Application Support/PortsManager/history.json`, keyed by project path and seeded from each process's real start time. Delete that file to reset.

### Remote ports

A dev server on a VM is only reachable through an ssh tunnel, and the usual ways to get one are a terminal window you must not close or a VS Code window you did not want open. Ports Manager keeps the tunnel instead, as a row in the same list as everything local.

Hosts come from `~/.ssh/config`. That file already holds the user, the key and any jump host, so this app never stores a credential of its own: every tunnel is launched as `ssh <alias>` and the real ssh client resolves the rest. Hit **Scan for listening ports** and it asks the machine what it is serving (`ss`, falling back to `netstat`, falling back to `lsof`) and lists the ports with the process holding each one, so you can forward `vite` without remembering it was on 5173.

Each forward runs one `ssh -N -L 127.0.0.1:LOCAL:127.0.0.1:REMOTE host` child process with:

| Option | Why |
|---|---|
| `ExitOnForwardFailure=yes` | a tunnel that cannot bind should fail loudly, not connect and serve nothing |
| `BatchMode=yes` | a password prompt inside a menu bar app is invisible, so it fails fast with a readable reason instead |
| `ServerAliveInterval=15`, `ServerAliveCountMax=3` | a laptop that sleeps or changes network drops the tunnel within about 45 seconds instead of hanging |

Readiness is measured the way a browser measures it: the row turns green when the local port accepts a connection, not when ssh merely started. Anything that exits unexpectedly is restarted with backoff (2, 4, 8, 16, 30 seconds); anything that will not fix itself, such as `Permission denied (publickey)` or a failed host key check, stops and shows the reason instead of retrying forever. Forwards persist to `~/Library/Application Support/PortsManager/forwards.json` and reopen at launch.

Quitting closes every tunnel. A force-quit cannot, so at launch any leftover ssh process matching a saved forward is cleared out before the new one takes the port.

This is the one part of Ports Manager that touches the network, and only the hosts you named.

## Interacting with it

Click the menu bar icon to open the panel. It hangs directly under the icon, floats above ordinary windows, does not steal focus from whatever you were doing, and closes on an outside click or Escape.

**Click any row** for its actions: open the served URL, reveal the project in Finder, open a terminal there, copy the PID, plus the full command line, every port, bind scope, exact start time and first run. Then **Stop process** (SIGTERM, escalating to SIGKILL after 3 seconds) or **Force kill**. Right-click does the same.

**Click the trailing icon** for the one obvious action: a blue globe opens `http://localhost:PORT`, a terminal glyph opens a terminal in the project directory.

**Remote rows** work the same way. Click one to open or close its tunnel, restart it, toggle whether it opens at launch, edit it or remove it. The route column reads `REMOTE -> LOCAL`, and the trailing icon is a globe when the forwarded port answered HTTP, or a link glyph that copies `localhost:PORT` when it did not, since a forwarded Postgres has no page to open.

The **plus** button adds a remote forward. The **gear** holds Show all listeners, Refresh now, Forward a remote port and Launch at login. The **power** button quits, closing every tunnel on the way out.

### Reading a row

A coloured dot carries health: green is fine, red means CPU above 25% and tints the whole row, slate marks a service. CPU shows a dash when idle, because ten repetitions of `0.0%` bury the one row that is actually burning a core. Memory is a bar scaled against the heaviest process currently running, so relative weight is visible without reading numbers.

## Limits

- **TCP listeners only.** UDP-only services and jobs with no port are invisible. Remote forwards are local-to-remote (`-L`) only; there is no reverse tunnel.
- **ssh must work non-interactively.** A key with a passphrase has to be in the agent already, because `BatchMode` means the app can never prompt you for one.
- **Your processes only.** Root-owned and other users' listeners need elevated privileges to inspect, so they do not appear.
- **Mobile apps are not visible**, but their dev-side tooling is. You see the Metro bundler and `adb`, not the app running on a simulator or device.
- **Ad-hoc signed**, which is fine when you build it yourself, but means the compiled `.app` cannot simply be zipped and sent to someone else. Redistributing a prebuilt binary needs a Developer ID and notarization.
- **Not App Store material.** The sandbox forbids spawning `lsof`, inspecting foreign processes, and signalling them, and no entitlement grants those.

## Uninstall

```bash
pkill -x PortsManager
rm -rf /Applications/PortsManager.app
rm -rf ~/Library/Application\ Support/PortsManager
```

## License

MIT
