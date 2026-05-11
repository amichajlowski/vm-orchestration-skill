# vm-orchestration-skill

Portable, self-contained distribution of the **`linux-ai-lab`** Claude Code skill
and its companion repository skeleton for managing local Linux ARM64 VMs on
macOS Apple Silicon via [Lima](https://lima-vm.io/) + cloud-init + Taskfile.

Clone this repo on a fresh Mac, run `./install.sh`, and Claude Code in any
session under your `linux-ai-lab` checkout will know how to create, snapshot,
rebuild, and tear down VMs — without touching VirtualBox, UTM, Multipass, or raw
QEMU.

---

## What you get

```
vm-orchestration-skill/
├── README.md             # this file
├── install.sh            # one-shot installer (brew deps + skill + repo skeleton)
├── skill/                # the Claude Code skill (copied to ~/.claude/skills/linux-ai-lab)
│   ├── SKILL.md          # operating manual: rules, decision matrices, failure protocol
│   └── reference/
│       ├── verb-cheatsheet.md     # 20 Taskfile verbs documented with examples
│       ├── instance-template.yaml # fillable skeleton for lima/instances/<name>.yaml
│       └── cloud-init-recipes.md  # zram+swap, qemu-guest-agent, vz NIC fallback, etc.
└── repo-skeleton/        # the linux-ai-lab repo bootstrap (rsynced to ~/Tools/vm-orchestration/linux-ai-lab)
    ├── Taskfile.yml      # 20 verbs: validate, create, start, stop, rebuild, snapshot, revert, ...
    ├── .gitignore
    ├── .sops.yaml        # secrets-at-rest config (age key placeholder)
    ├── .yamllint
    ├── cloud-init/
    │   ├── base.yaml             # canonical zram + swap stanza (copy into per-VM files)
    │   └── examples/minimal.yaml # bare-minimum cloud-init for a new VM
    ├── lima/
    │   ├── templates/ubuntu-base.yaml  # base defaults: cpus=4, memory=2GiB, disk=30GiB, vmType=qemu
    │   └── instances/
    │       ├── .gitkeep
    │       └── cloud-init -> ../../cloud-init   # symlink Lima's provision: file: resolver needs
    └── scripts/          # invoked by Taskfile.yml — kept small and shell-only
        ├── create-vm.sh
        ├── delete-vm.sh
        ├── doctor.sh
        ├── upgrade-vm.sh
        ├── validate.sh
        ├── vm-info.sh
        ├── vm-ip.sh
        ├── vm-logs.sh
        ├── vm-ssh-config.sh
        └── wait-for-ssh.sh
```

---

## Prerequisites

- **macOS** on **Apple Silicon** (M1/M2/M3/M4). The skill is ARM64-only by
  design; x86_64 guests via Rosetta are deliberately not used.
- **Homebrew** — https://brew.sh
- **Claude Code** — https://claude.com/claude-code (the skill goes in
  `~/.claude/skills/`).
- **macOS Full Disk Access** for your terminal app (System Settings → Privacy &
  Security → Full Disk Access). Required by Lima on Sequoia+ — without it
  `limactl start` can hang silently.

The installer handles every other tool.

---

## Install

```bash
git clone <this-repo-url> vm-orchestration-skill
cd vm-orchestration-skill
./install.sh
```

What that does:

1. Verifies macOS + arm64.
2. `brew install` of `lima`, `go-task`, `sops`, `age`, `socket_vmnet`
   (idempotent — skips packages already present).
3. Installs `socket_vmnet` at `/opt/socket_vmnet` owned `root:wheel`. Lima
   refuses user-writable parent directories for the privileged helper, so this
   step is mandatory if you want cross-VM networking on `lima: shared`.
4. Writes `/etc/sudoers.d/lima` (narrow grant — `%everyone` may invoke
   `socket_vmnet` with specific args; no general NOPASSWD).
5. Copies `skill/` to `~/.claude/skills/linux-ai-lab/` (Claude auto-loads).
6. Rsyncs `repo-skeleton/` to `~/Tools/vm-orchestration/linux-ai-lab/`
   (`--ignore-existing` — never clobbers per-VM YAML you already wrote).
7. Re-creates the `lima/instances/cloud-init -> ../../cloud-init` symlink that
   Lima's `provision: file:` path resolver requires (Lima rejects `../`
   segments, so the repo uses a symlink).

### Custom paths

```bash
./install.sh --skill-dir ~/.claude/skills/linux-ai-lab \
             --repo-dir  ~/code/linux-ai-lab
```

### Skip individual steps

```bash
./install.sh --skip-brew            # already installed
./install.sh --skip-socket-vmnet    # no cross-VM networking needed
./install.sh --skip-repo            # only push skill to Claude
./install.sh --skip-skill           # only materialize repo
```

### Verify

```bash
cd ~/Tools/vm-orchestration/linux-ai-lab
task doctor      # checks lima, qemu, socket_vmnet, age, sops, FDA hint
task --list      # all 20 verbs
```

In Claude Code:

```bash
cd ~/Tools/vm-orchestration/linux-ai-lab
claude
> create a ubuntu vm named devbox with 4 cpus and 8gb memory
```

The skill auto-engages because the cwd is under `linux-ai-lab/`.

---

## How the skill works

```
User → Claude (linux-ai-lab skill) → edit Git-tracked files → task <verb> → Lima → cloud-init → VM
```

The skill is an **operating manual**, not a controller. It tells Claude:

- **Which files to edit** — `lima/instances/<name>.yaml` for hardware,
  `cloud-init/<name>.yaml` for in-guest config, `lima/templates/ubuntu-base.yaml`
  for repo-wide defaults.
- **Which verb to invoke** — `task create` for new VMs, `task stop` + `task
  start` for instance-YAML changes (cpus, memory, disk, ports), `task rebuild`
  only when in-guest provisioning must re-run from scratch, `task snapshot` +
  `task --yes revert` for safe experimentation (qemu vmType only).
- **Which method is lightest** — live > stop+start > rebuild. The decision
  matrix in `SKILL.md` keeps Claude from rebuilding when a `limactl shell`
  restart would do.
- **Hard rules** — Git-tracked files are the source of truth; no SSH-driven
  configuration; never auto-destroy a failed VM; never bypass interactive
  prompts on `destroy` / `rebuild` / `revert`; zram + swap baseline mandatory on
  every per-VM cloud-init; `qemu-guest-agent` mandatory on qemu VMs and
  forbidden on vz VMs; vz NIC fallback DHCP mandatory on non-Ubuntu vz VMs.
- **Failure protocol** — 17 documented failure modes from `limactl: command not
  found` to "snapshot returns `Migration is disabled when VirtFS export path ...
  is mounted`" with the exact remediation for each.

### vmType: qemu vs vz

The base template ships `vmType: qemu` so snapshots work. Override per-instance
to `vz` when you don't need snapshots — faster boot, near-native disk I/O via
Apple virtio, near-native network via vmnet. Both backends are first-class; the
skill handles the per-backend cloud-init requirements automatically (qemu →
`qemu-guest-agent`; non-Ubuntu vz → NIC fallback DHCP drop-in).

Full matrix lives in `skill/SKILL.md` under **vmType decision**.

### Cross-VM networking

`lima: shared` over `socket_vmnet` puts every VM on `192.168.105.0/24`.
`vzNAT: true` puts vz VMs on Apple's `bridge100` — a different bridge,
intentionally isolated. The skill picks the right one.

---

## Repo layout philosophy

The companion repo is deliberately minimal. From `SKILL.md`:

> The repo deliberately limits itself to `lima/`, `cloud-init/`, `scripts/`,
> `Taskfile.yml`, and `README.md`. Do not extend the layout without surfacing a
> question first.

No Ansible, no Helm, no Pulumi, no Make, no CI. Lima YAML + cloud-init YAML +
Taskfile + shell scripts. If the skill thinks a problem needs more, it asks
before adding anything.

---

## Updating

When this repo gains a new SKILL.md revision or new helper script, run the
installer again:

```bash
cd vm-orchestration-skill
git pull
./install.sh
```

`--ignore-existing` on the repo-skeleton rsync means your per-VM files are
preserved. The skill files always overwrite (they're the operating manual; you
should not edit them in-place — file an issue or PR upstream).

---

## Uninstall

```bash
rm -rf ~/.claude/skills/linux-ai-lab
# optionally:
rm -rf ~/Tools/vm-orchestration/linux-ai-lab
# socket_vmnet sudoers grant is narrow but persistent — remove if you want:
sudo rm /etc/sudoers.d/lima
sudo rm -rf /opt/socket_vmnet
brew uninstall lima go-task sops age socket_vmnet
```

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `limactl start` hangs silently on first run | Grant Full Disk Access to your terminal (Sequoia+). |
| `socket_vmnet: command not found` from `task create` | Re-run `./install.sh` without `--skip-socket-vmnet`. |
| `Permission denied` writing `/opt/socket_vmnet` | Installer ran without sudo prompt access — re-run in a terminal where you can authenticate. |
| `task: command not found` | `brew install go-task`. |
| `task create` exceeds 30-minute timeout | `CREATE_TIMEOUT=45m task create VM=<name>` and check `task logs VM=<name>`. |
| Snapshot returns `unimplemented` | VM is `vmType: vz`; vz cannot snapshot. Switch the instance to `qemu` (rebuild) or accept the limitation. |
| `apt-get update` hangs in a VM on corp VPN | VPN split-DNS poisons `lima: shared`. Pin a resolver in `/etc/netplan/60-dns.yaml` or disable the VPN during VM use. |

Every failure mode the skill knows about is enumerated in `skill/SKILL.md`
under **Failure protocol**.

---

## License

Code and skill content released under the same terms as the upstream
`vm-orchestration` repo this was extracted from. Add a `LICENSE` file before
publishing externally.
