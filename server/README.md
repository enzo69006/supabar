# supa

Debian and Ubuntu command for self-hosted Supabase on a VPS. SupaBar, the macOS menu bar app, talks to `/usr/local/bin/supa` over SSH.

The installer does not create an instance. It does not change `/opt/supabase/instances` or an existing `/opt/supabase/src`.

## Install

Debian or Ubuntu, as root. A first run with no flag only prints this help and changes nothing.

```bash
sudo ./install.sh
sudo ./install.sh --yes
```

From the Git repository:

```bash
curl -fsSL https://raw.githubusercontent.com/enzo69006/supabar/main/server/install.sh | sudo bash -s -- --yes
```

`--yes` installs Docker Engine and the Compose plugin when they are missing, clones the Supabase docker template used by this release, and copies `supa` to `/usr/local/bin/supa`. The first `supa create` downloads the container images. That can take several minutes.

`supa` must run as root. It refuses to start an instance when available RAM plus free swap is under 1300 MB. Do not pass `--force` on a server that runs other services.

## Commands

```text
supa create NAME
supa start NAME
supa stop NAME
supa restart NAME
supa list
supa info NAME
supa logs NAME [SERVICE]
supa delete NAME
```

`delete` asks you to type the name again. It removes the instance and its data.

Ports listen on `127.0.0.1` only. Open them from your computer with an SSH tunnel, or use SupaBar.
