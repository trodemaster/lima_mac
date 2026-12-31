# lima_mac

Lima configurations and tooling for running macOS guest VMs on Apple Silicon. Replaces Tart
as the mechanism for modern macOS CI runners and provides a consistent environment for testing
[blakeports](https://github.com/trodemaster/blakeports) ports across multiple macOS versions.

The `Makefile` is the single entry point for all VM lifecycle operations. In-guest
configuration (password, sudo, auto-login, SSH keys) is handled by `configure.sh`, which runs
inside the VM at first boot via Lima's provisioning system. MacPorts installation is a separate
explicit step (`macports.sh`) run once after VM creation before runner registration.

Runner registration is optional — VMs are useful standalone for manual testing. When needed for
CI, `make register-*` generates a fresh GitHub Actions token on the host and installs the runner
service inside the VM over SSH.

---

## Architecture

```
lima_mac/
  Makefile           ← VM lifecycle + MacPorts install + runner registration
  configure.sh       ← in-guest setup at first boot (password, auto-login, SSH keys)
  macports.sh        ← install Xcode CLT + MacPorts in the VM (run once, explicit)
  dotfiles.sh        ← apply dotfiles with chezmoi; by hand only, never part of a build
  .envrc             ← local secrets (gitignored, copy from example.envrc)
  macos-26.yaml      ┐
  macos-15.yaml      ┘

blakeports/
  scripts/ghrunner       ← runner registration (limactl SSH → install runner service)
  scripts/installmacports← configures sources.conf + port sync (runs at workflow time)
  .github/workflows/     ← build-*.yml CI jobs that run on the registered runners
```

```mermaid
flowchart TD
    Makefile["lima_mac/Makefile\n(VM lifecycle + register)"]
    configure["configure.sh\n(in-guest: first boot)"]
    macports["macports.sh\n(in-guest: CLT + MacPorts)"]
    envrc[".envrc\n(local secrets)"]
    yamls["*.yaml\n(VM configs)"]
    limact["limactl + Lima.app\n(Virtualization.framework)"]
    ghrunner["blakeports/scripts/ghrunner\n(runner registration)"]
    installmacports["blakeports/scripts/installmacports\n(sources.conf + port sync)"]
    gh["github.com/trodemaster/blakeports\n(workflows + CI)"]

    Makefile -->|"create / start / stop"| limact
    Makefile -->|reads| yamls
    Makefile -->|"make macports-*"| macports
    Makefile -->|"make register-*"| ghrunner
    limact -->|"mounts at /Volumes/lima_mac"| envrc
    limact -->|"mounts at /Volumes/lima_mac"| macports
    limact -->|"provision: runs"| configure
    ghrunner -->|"gh api: generate token"| gh
    ghrunner -->|"ssh: install runner service"| limact
    limact -->|"runner connects outbound"| gh
    gh -->|"workflow_dispatch: build job"| installmacports
    installmacports -->|"port install"| gh
```

---

## VM Targets

| Make target     | Lima instance   | Runner label    | macOS version          | Purpose               |
|-----------------|-----------------|-----------------|------------------------|-----------------------|
| `macos-26`      | `macos-26`      | `macOS_26`      | 26.4 Tahoe             | Current release       |
| `macos-15`      | `macos-15`      | `macOS_15`      | 15.6.1 Sequoia         | N-1 major release     |

---

## First-time runner setup

The full sequence to bring a VM from nothing to a working GitHub Actions runner:

```bash
# 1. Create the VM — provisions macOS, runs configure.sh (~10 min)
make macos-26

# 2. Start the VM
make run-26

# 3. Install Xcode CLT + MacPorts inside the VM (~10-30 min, runs once)
#    macOS 15: downloads binary PKG from macports.org
#    macOS 26: also downloads binary PKG (MacPorts-*.pkg now available for Tahoe)
make macports-26

# 4. Register as a GitHub Actions runner
make register-26
```

After the first `make macports-*`, subsequent workflow runs are faster because the ports tree
is already indexed (`portindex` only re-runs when sources change).

### All three runners

```bash
make macos-26 && make run-26 && make macports-26 && make register-26
make macos-15 && make run-15 && make macports-15 && make register-15
```

---

## Prerequisites

- Apple Silicon Mac running macOS 15+
- Lima 2.1+ (install via MacPorts: `sudo port install lima`)
- `Lima.app` at `/Applications/MacPorts/Lima.app` — required for GUI on macOS 26
  (Lima installed via MacPorts places this automatically)
- `gh` CLI authenticated (`gh auth status`)
- `jq` installed

---

## Secrets setup

```bash
cp example.envrc .envrc
# edit .envrc — all variables are optional
direnv allow     # or: source .envrc
```

Variables are sourced by `configure.sh` inside the VM at provision time via the
`/Volumes/lima_mac/.envrc` mount.

---

## Makefile reference

### VM lifecycle

| Target              | Description                                                       |
|---------------------|-------------------------------------------------------------------|
| `macos-26`          | Create macOS 26 VM (first-time: create + provision + stop)        |
| `run-26`            | Start macOS 26 VM                                                 |
| `macports-26`       | Install Xcode CLT + MacPorts in macOS 26 VM (**run once**)        |
| `clean-26`          | Force-stop and remove macOS 26 VM                                 |
| `macos-15`          | Create macOS 15 VM                                                |
| `run-15`            | Start macOS 15 VM                                                 |
| `macports-15`       | Install Xcode CLT + MacPorts in macOS 15 VM (**run once**)        |
| `clean-15`          | Force-stop and remove macOS 15 VM                                 |
| `status`            | Show status of all Lima instances                                 |

### Runner registration (VM must be running)

| Target              | Description                                       |
|---------------------|---------------------------------------------------|
| `register-26`       | Register macOS 26 as GitHub Actions runner        |
| `unregister-26`     | De-register macOS 26 runner (VM preserved)        |
| `register-15`       | Register macOS 15 as GitHub Actions runner        |
| `unregister-15`     | De-register macOS 15 runner                       |

Override defaults:

```bash
make macos-26 LIMACTL=/opt/local/bin/limactl
make register-26 GHRUNNER=/path/to/ghrunner
```

---

## Environment variables (`.envrc`)

Copy `example.envrc` to `.envrc` (gitignored). Variables are read by `configure.sh`
inside the VM on every boot via the shared volume mount. Keep the file the same on each
host (far-star, umac).

| Variable        | Default | Purpose                                                       |
|-----------------|---------|---------------------------------------------------------------|
| `MACOS_PASSWORD` | —      | Password of the guest account, the same on every VM. CI jobs can read it in the guest, so use one you use nowhere else |
| `SSH_PUBLIC_KEY` | —      | Injects a specific SSH public key into `authorized_keys`       |
| `AUTO_LOGIN`    | `1`     | Set to `0` to not re-apply auto-login after an OS update. To turn auto-login off, set `osOpts.Darwin.autoLogin: false` in the yaml |

Lima creates the guest account with a random password and turns on automatic login
(`osOpts.Darwin.autoLogin` in each `macos-*.yaml`). `configure.sh` then changes the account,
login keychain, automatic login and `~/password` to `MACOS_PASSWORD`. To change it later,
edit `.envrc` and restart the VM.

## Seeing the screen

The 15, 26 and 27 VMs run without a window (`video.display: headless`). Use Screen Sharing
from the host, with `MACOS_PASSWORD`:

```bash
open vnc://blake@lima-macos-27.local
```

From any other machine, connect to the host's own name and the VM's port. The same address
works away from home over Tailscale.

| VM | Screen Sharing | SSH (on the host's 127.0.0.1 only) |
|---|---|---|
| macOS 15 | `umac.jibb.tv:5915` | 2215 |
| macOS 26 | `far-star.jibb.tv:5926` | 2226 |
| macOS 27 | `far-star.jibb.tv:5927` | 2227 |

**In the Screens app, enter the host's IP address, not its name.** With `umac.jibb.tv` and port
5915, Screens 5.10.12 found umac through Bonjour and connected to umac's own Screen Sharing on
port 5900. That looks like a wrong password or a closed connection. Add the entry with **+**, not
from Nearby. The IP also works over Tailscale, through the subnet route. To look it up:

```bash
dscacheutil -q host -a name umac.jibb.tv
```

Lima can't open the guest's port 22 to the network, so SSH goes through the host:

```bash
ssh -J far-star -p 2227 blake@127.0.0.1
```

The ports are set by `portForwards` and `ssh.localPort` in each `macos-*.yaml`. The Screen
Sharing port runs over Lima's SSH connection to the VM. If it stops answering while the VM
is up, restart the VM with `make restart-NN`.

`configure.sh` turns the service on. `macos-setup` (`make patch-NN`, part of every build)
writes the Screen Recording and input permissions it needs; without them the login works but
the screen is black.

MacPorts installation (`make macports-*`) is independent of these variables — it is not
controlled by `configure.sh` and is always explicit.

---

## macports.sh

`macports.sh` is shared into the VM at `/Volumes/lima_mac/macports.sh` via the virtiofs
mount. The `make macports-*` targets run it with `limactl shell`. It is idempotent — safe to
re-run.

What it does:
1. **Xcode CLT** — headless install via `softwareupdate` (the `xcode-select --install`
   flag opens a GUI dialog and cannot be used over SSH)
2. **MacPorts** — downloads the binary `.pkg` from the GitHub releases API matching the
   current macOS major version (`MacPorts-X.Y.Z-<MAJOR>-<Codename>.pkg`). Falls back to
   building from source tarball if no PKG is found for the running macOS version
3. **macports.conf** — appends `applications_dir`, `preferred_hosts mirror.fcix.net` and
   `host_blacklist rsync.macports.org`: fcix is tried first, then Fastly
   (packages/distfiles.macports.org), which has every file the origin has.
   `archive_sites.conf` stays stock
4. **`port selfupdate`** — syncs the ports tree

> **Note:** `sources.conf` is intentionally left alone by `macports.sh`. It is configured at
> workflow run time by `blakeports/scripts/installmacports`, which points it to the GitHub
> Actions runner workspace checkout of blakeports.

---

## How workflow builds work

When a `build-*.yml` workflow runs on a Lima runner:

1. GitHub dispatches the job to the runner service (`/opt/actions-runner`)
2. `actions/checkout` checks out `blakeports` into
   `/opt/actions-runner/_work/blakeports/blakeports`
3. `./scripts/installmacports` runs — configures `sources.conf` to point to that checkout,
   runs `port -v sync` (fast after first run, skipped if already configured)
4. `port lint`, `sudo port install`, etc. run against the local blakeports overlay

The first workflow run after `make macports-*` takes longer because `portindex` must index
the full ports tree (~77,000 ports). Subsequent runs are fast.

---

## IPSW URL reference

IPSW files are downloaded from Apple's CDN at VM creation time. URLs are hardcoded in each
YAML file. To find URLs for new releases, the community-maintained index at
[insidegui/VirtualBuddy data/ipsws_v2.json](https://github.com/insidegui/VirtualBuddy/blob/main/data/ipsws_v2.json)
is a convenient lookup — these are Apple's own public CDN links.

---

## Known limitations

**macOS 26 requires `Lima.app` bundle** — macOS 26 (Tahoe) enforces that processes creating
a `VZVirtualMachineView` run inside a registered `.app` bundle. A plain `limactl` binary
crashes with `SIGTRAP`. Install Lima via MacPorts; `Lima.app` is placed automatically at
`/Applications/MacPorts/`. See upstream issue
[lima-vm/lima#4743](https://github.com/lima-vm/lima/issues/4743).

**`port sync` is slow on first workflow run** — After fresh MacPorts installation,
`portindex` must build the full port index (~77k ports). This takes 10-20 minutes on the
first CI run. It is a one-time cost per VM; subsequent runs skip the sync.

**Simultaneous VM limit** — Apple Virtualization.framework may limit concurrent macOS guest
VMs on a single host. All three instances running simultaneously has not been tested.

**No automatic port forwarding** — macOS guests do not implement Lima's port forwarding
protocol. Use the `vzNAT` IP directly or manual `ssh -L` tunnels.

**`/run` is read-only on macOS guests** — Lima's SSH auth socket link step always fails,
causing `limactl list` to show `DEGRADED`. The VM is fully functional; this is cosmetic.
