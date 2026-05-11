# Taskfile verb cheat sheet

13 lifecycle verbs + 7 helper verbs (`list`, `logs`, `doctor`, `ip`, `ssh-config`, `cp`, `prune-cache`). Lifecycle verbs are the only sanctioned way to change a VM's existence or declared shape. Helper verbs are read-only or single-shot utilities. Each row tells you what the verb does, when to reach for it, what fails it, and what comes next.

> All `task` invocations assume cwd = `linux-ai-lab/`. If `pwd` ends in `vm-orchestration`, `cd linux-ai-lab` first, or use `task -d <repo>/linux-ai-lab <verb>` from elsewhere.

## At-a-glance — lifecycle verbs (13)

| Verb | Required vars | Prompt? | Calls |
|---|---|---|---|
| `task validate` | — | no | `scripts/validate.sh` |
| `task create` | `VM` | no | `scripts/create-vm.sh` → `scripts/wait-for-ssh.sh` |
| `task start` | `VM` | no | `limactl start "{{.VM}}"` |
| `task stop` | `VM` | no | `limactl stop "{{.VM}}"` |
| `task shell` | `VM` | no | `limactl shell "{{.VM}}"` |
| `task info` | `VM` | no | `scripts/vm-info.sh` |
| `task destroy` | `VM` | yes | `scripts/delete-vm.sh` |
| `task rebuild` | `VM` | yes | `validate.sh` → `destroy` → `create` |
| `task upgrade` | `VM` | no | `scripts/upgrade-vm.sh` (apt dist-upgrade in guest) |
| `task snapshot` | `VM`, `NAME` | no | `limactl snapshot create` |
| `task revert` | `VM`, `NAME` | yes | `limactl snapshot apply` |
| `task snapshots` | `VM` | no | `limactl snapshot list` |
| `task delete-snapshot` | `VM`, `NAME` | yes | `limactl snapshot delete` |

## Helpers — read-only / single-shot (7)

| Verb | Required vars | Calls |
|---|---|---|
| `task list` | — | `limactl list` |
| `task logs` | `VM` | `scripts/vm-logs.sh` (tails serial + HA + limactl logs from `~/.lima/<VM>/`) |
| `task doctor` | — | `scripts/doctor.sh` (checks Lima, Task, yamllint, cloud-init CLI, socket_vmnet, sudoers, repo cwd) |
| `task ip` | `VM` | `scripts/vm-ip.sh` (SSH endpoint + in-guest IPv4 interfaces) |
| `task ssh-config` | `VM` | `scripts/vm-ssh-config.sh` (path + contents of Lima's generated SSH config) |
| `task cp` | `SRC`, `DST` | `limactl copy "{{.SRC}}" "{{.DST}}"` |
| `task prune-cache` | — | `limactl prune --keep-referred` |

None of these prompt. `list`, `logs`, `doctor`, `ip`, `ssh-config` are pure read-only. `cp` writes a file inside one VM (or pulls a file out). `prune-cache` deletes only unreferenced cache objects.

`Prompt? yes` means Taskfile asks for interactive confirmation. An agent invocation hangs there. The user runs `task --yes <verb>` to bypass; the agent must not.

## validate

```
task validate
```

What it does: yamllint, `limactl validate` on every file in `lima/templates/` and `lima/instances/`, reference check (every `cloud-init/...yaml` string in Lima YAML must resolve to a real file), `cloud-init schema` on each file under `cloud-init/` if the `cloud-init` CLI is on the host.

When to use: after every YAML edit; before any operation that creates or destroys.

Common failures:
- `[ERROR] Referenced cloud-init file does not exist: cloud-init/foo.yaml` → you wrote a path that does not exist. Either create the file or fix the reference.
- `limactl validate ... error: ...` → invalid Lima YAML.
- `yamllint` failures → the `.yamllint` config relaxes most rules; remaining failures are real syntax.

## create

```
task create VM=<name>
# optional: extend Lima's internal start timeout (default 30m)
CREATE_TIMEOUT=45m task create VM=<name>
```

What it does: validates, then `limactl start --timeout="$CREATE_TIMEOUT" lima/instances/<name>.yaml`, then waits for shell readiness via `scripts/wait-for-ssh.sh` (120-second poll).

When to use: bringing a new VM up for the first time. The instance file at `lima/instances/<name>.yaml` must exist.

Common failures:
- `Missing instance file: lima/instances/<name>.yaml` → write the file first; see [instance-template.yaml](instance-template.yaml).
- `did not receive an event with the "running" status` → boot exceeded the timeout. Surface to user; consider `CREATE_TIMEOUT=45m`. Do not auto-destroy.

After it returns: `task info VM=<name>` to confirm.

## start / stop

```
task start VM=<name>
task stop  VM=<name>
```

For instances that were already created and have a Lima state directory under `~/.lima/<name>/`. `task start` does not consume the YAML file; it uses the cached config from when the instance was created.

If the instance YAML changed since last start, `task start` does NOT pick up the change. Use `task rebuild` instead.

## shell

```
task shell VM=<name>
```

Drops you into the guest. Use for inspection only; configuration changes go in cloud-init or the instance YAML and are applied via rebuild.

## info

```
task info VM=<name>
```

Prints `limactl list <name>` plus a batched in-guest probe (hostname, kernel, network, uptime). Cheap and read-only.

## destroy

```
task destroy VM=<name>
# (interactive: confirms before deleting)
```

Removes the VM and `~/.lima/<name>/`. Lima snapshots are stored inside that directory and are deleted with it.

Agent rule: propose, do not execute non-interactively. If you must run it as part of a scripted flow you authored, surface the proposal and the consequence to the user first.

## rebuild

```
task rebuild VM=<name>
# (interactive: confirms before destroying)
```

Validates → destroys → creates. The reproducibility test: if `task rebuild` produces a working VM identical to your repository state, the repo is the truth.

Side effects: discards VM-local state and snapshots. If a snapshot represents work to keep, copy it out first.

## upgrade

```
task upgrade VM=<name>
```

Runs `apt-get update && apt-get dist-upgrade && apt-get autoremove` inside a running VM via `limactl shell`. The only sanctioned SSH-driven mutation verb — scope is restricted to package version advancement.

Use when:
- Immediately after `task create` to pull security updates the cloud image predates.
- For mid-cycle security upgrades on a long-lived VM where `task rebuild` would discard wanted state.

Do NOT use to add new packages or change configuration. Those go in `cloud-init/<vm>.yaml` and require `task rebuild`.

If a kernel or libc was upgraded, reboot the guest: `task stop VM=<name> && task start VM=<name>`. The script appends a timestamped line to `/var/log/linux-ai-lab-upgrades.log` in the guest.

Failures: VM not running → script exits with guidance. apt resolver conflicts → script aborts; investigate by hand via `limactl shell`.

## snapshot / revert / snapshots / delete-snapshot

```
task snapshot        VM=<name> NAME=<tag>     # save
task snapshots       VM=<name>                 # list
task revert          VM=<name> NAME=<tag>     # restore (interactive)
task delete-snapshot VM=<name> NAME=<tag>     # remove (interactive)
```

Requires `vmType: qemu` plus `mountType: reverse-sshfs` (or no mounts at all). On `vmType: vz` Lima returns `fatal: unimplemented`.

After `task revert`, the SSHFS reverse tunnel may report `Transport endpoint is not connected` for a few seconds. Open `limactl shell <name>` once to reconnect — cosmetic only, snapshot integrity intact.

Common pattern:
```
task snapshot VM=devbox NAME=before-upgrade
# … run the risky command in-VM …
# if it broke things:
task --yes revert VM=devbox NAME=before-upgrade   # user runs, not the agent
# clean up:
task --yes delete-snapshot VM=devbox NAME=before-upgrade
```

## list

```
task list
```

One-line wrapper around `limactl list`. Shows every Lima VM on the host with state, forwarded SSH port, and resource shape. Run before any other operation if you are not sure what exists.

## logs

```
task logs VM=<name>          # last 200 lines of each log
LINES=500 task logs VM=<name>  # not yet supported — tail length is fixed at 200 in the script; edit it if you need more
```

Tails host-side serial / HA / limactl-stderr logs from `~/.lima/<name>/`. Use after a failed `task create` or when a VM hangs at boot. The script also prints the in-guest cloud-init log commands you can run if the VM is reachable — but does not run them itself (that would be a mutation step via `limactl shell`).

Common patterns:
- `task create VM=foo` fails → `task logs VM=foo` → look for cloud-init schema errors or netplan failures.
- VM exists but `task shell` hangs → `task logs VM=foo` → check `ha.stderr.log` for socket_vmnet errors.

## doctor

```
task doctor
```

Read-only host preflight. Verifies:
- macOS + Apple Silicon
- `limactl`, `task`, `yamllint`, `cloud-init` (optional) on PATH
- `/opt/socket_vmnet/bin/socket_vmnet` exists and is owned `root:wheel`
- `/etc/sudoers.d/lima` is present
- `~/.lima` exists and the cloud-image cache size
- cwd is the `linux-ai-lab` repo root

Exits non-zero on hard failures, zero with warnings on optional gaps. Run this on a new Mac, after a macOS upgrade, or when `task create` fails for non-obvious reasons.

## ip

```
task ip VM=<name>
```

Prints the host-side SSH endpoint (`127.0.0.1:<forwarded-port>`) and every non-loopback in-guest IPv4 interface. Use this to find the address one VM should use to reach another on the `lima: shared` bridge (192.168.105.0/24). On vz VMs you will also see the mandatory user-mode NIC at 192.168.5.x — that is Lima's control plane, not for your workloads.

Common patterns:
- "What address should app01 use to reach db01?" → `task ip VM=db01` → use the `lima0` line.
- "Why can't I ssh in from outside Lima?" → confirm the endpoint is `127.0.0.1`; Lima only forwards to localhost by default.

## ssh-config

```
task ssh-config VM=<name>
```

Prints `~/.lima/<name>/ssh.config` — the per-VM SSH config Lima regenerates on every `limactl start`. Use it for IDE remote-SSH plugins or for `ssh -F`:

```
ssh -F ~/.lima/<name>/ssh.config lima-<name>
```

Or include it from `~/.ssh/config`:

```
Include ~/.lima/<name>/ssh.config
```

Failures: VM never started → no config file yet. Run `task start VM=<name>` first.

## cp

```
task cp SRC=./app.tar.gz DST=test2:/tmp/app.tar.gz   # host → guest
task cp SRC=test2:/var/log/syslog DST=./syslog       # guest → host
```

Thin wrapper around `limactl copy`. The VM-side path uses `<vm>:<path>`. For repeated configuration drops, prefer `cloud-init/<vm>.yaml` `write_files:` so the change is reproducible. `task cp` is for one-shot artefact movement (logs, builds, debug dumps).

## prune-cache

```
task prune-cache
```

Runs `limactl prune --keep-referred`. Deletes cached cloud images and template downloads that are not referenced by any current instance or template. Lima re-downloads on demand if you reuse them. Inspect cache size first with `task doctor` (it prints the cache directory size).

Failures: none in normal use. If a VM is mid-creation while you prune, Lima will skip its in-flight blobs.

## Decision tree — "which verb do I want?"

```
new VM?
├── yes → write lima/instances/<name>.yaml + cloud-init/<name>.yaml → task validate → task create
└── no
    ├── change in repo files only?
    │   ├── change is hardware (cpus/memory/disk/mounts/networks/portForwards) or vmType
    │   │       → task rebuild VM=<name>
    │   ├── change is in-guest (packages/services/users/files/netplan)
    │   │       → task rebuild VM=<name>           (canonical: proves repo IS truth)
    │   │   or  → limactl shell + cloud-init reapply (fast iteration; not reproducible)
    │   └── change is host port forward only
    │           → task stop && task start          (often enough; rebuild is safe)
    ├── about to do something risky inside the VM?
    │   → task snapshot VM=<name> NAME=<tag> first
    ├── want to inspect?
    │   → task info / task shell
    ├── done with the VM?
    │   → task destroy VM=<name> (interactive)
    └── nothing changed; just want to confirm reproducibility?
            → task rebuild VM=<name>
```

## Quick reference: invoking from outside the repo

All verbs assume you are in the repo root (the directory containing `Taskfile.yml`). If you must invoke from elsewhere:

```
task -d /path/to/linux-ai-lab <verb> VM=<name>
```

`task -d` changes to the named directory before running. Keep this for the rare automation case; normal operation is from the repo root.
