# SupaBar

Self-hosted Supabase on a VPS: Debian command and macOS apps to create instances, open Studio, and copy client keys.

SupaBar is a macOS menu bar app. [`supa`](server/) is the Debian and Ubuntu command it calls over SSH. The app does not install anything on the server. If `supa` is missing, it shows the install command and leaves the server unchanged.

There is no signed download yet. Build the app from source. A release will come later.

## Server

Debian or Ubuntu, as root. The installer does not create an instance. It does not change `/opt/supabase/instances` or an existing `/opt/supabase/src`.

```bash
git clone https://github.com/enzo69006/supabar.git
cd supabar/server
sudo ./install.sh
sudo ./install.sh --yes
```

`--yes` is required. Without it, the script only prints what it would do.

Or:

```bash
curl -fsSL https://raw.githubusercontent.com/enzo69006/supabar/main/server/install.sh | sudo bash -s -- --yes
```

The first `supa create` downloads the container images. Details are in [server/README.md](server/README.md).

## Mac app

macOS 14 or later. No external dependencies.

```bash
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
./Scripts/make-app.sh
open SupaBar.app
```

Tests use a simulated SSH client. They do not contact a server.

`make-app.sh` builds `SupaBar.app` with no Dock icon. You can move it to `/Applications`.

The app is not signed or notarized. The first time you open it, macOS Gatekeeper may block it. Open System Settings → Privacy & Security and allow it, or right-click the app and choose Open.

The app is not sandboxed: it runs `/usr/bin/ssh` and uses the keys and `~/.ssh/config` already on the Mac. It never asks for or stores an SSH password.

## Use

1. On first launch, enter the host, the user (`root` by default), and the SSH port (`22` by default). **Test connection** runs `supa list`.
2. If the host key is unknown, connect once from Terminal with the command the app shows, then try again. SupaBar does not change `known_hosts` and does not disable host-key checking.
3. The menu lists instances (state, ports, RAM) and the server memory. It refreshes when you open the menu and when you press Refresh. It does not poll.
4. Start, stop, restart, or create an instance. One operation runs at a time for a given name. Create, start, and restart can take several minutes. If RAM is short, the server message is shown. The app never uses `--force`.
5. An instance reported as 7 of 10 containers stays in the list, with a “partially started” warning.
6. **Open Studio** opens the tunnel if needed, waits until HTTP responds (401 counts as ready), copies the Studio password, and opens `http://localhost:PORT_API`.
7. The tunnel listens only on `127.0.0.1`, for the API port and the database port. It reconnects after a drop or a wake, and every tunnel closes when the app quits.
8. **Copy .env** puts the local URL and the anon key on the clipboard. The Postgres URL and the service role key are copied separately. The service role key has full access and must never go in a client app.
9. Logs open in their own window. Delete asks you to type the name again, and it removes the data too.

Instance passwords and keys stay in memory. They are hidden by default, and the clipboard is marked as concealed.

## License

Apache License 2.0. See [LICENSE](LICENSE).
