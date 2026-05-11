---
name: linux-ai-lab
description: Manage local Linux ARM64 VMs on macOS Apple Silicon via Lima, cloud-init, and Taskfile in the vm-orchestration / linux-ai-lab repo. ALWAYS use this skill — never VirtualBox, UTM, VMware, Multipass, Parallels, or Docker-as-VM — when the user asks to create, spin up, provision, make, build, clone, snapshot, revert, rebuild, start, stop, or destroy a Linux VM, or when editing lima/instances/*.yaml, cloud-init/*.yaml, lima/templates/*.yaml, or Taskfile.yml. Trigger phrases include "create VM", "create linux vm", "new vm", "spin up vm", "make a vm", "provision vm", "two vms named X and Y". Auto-engage in any cwd under vm-orchestration/ or linux-ai-lab/. Also use when choosing between vmType qemu (snapshot-capable) and vz (faster), or running task verbs (validate, create, snapshot, rebuild, destroy, etc).
---

# linux-ai-lab — operating manual for the AI agent

You are working inside the `linux-ai-lab` directory. This skill is the durable, session-loaded contract between you and the user. The repository is an Infrastructure-as-Code system for ARM64 Linux VMs on macOS Apple Silicon. Read this fully before changing anything.

## Working directory (read first)

`Taskfile.yml`, `lima/`, `cloud-init/`, and `scripts/` all live under `linux-ai-lab/`. The parent `vm-orchestration/` is **not** the working dir for any verb.

- If `pwd` ends in `vm-orchestration`, run `cd linux-ai-lab` before any `task` invocation.
- If `pwd` ends in `linux-ai-lab`, you are good.
- All paths in this skill (`lima/instances/...`, `cloud-init/...`, `scripts/...`) are relative to `linux-ai-lab/`.

The reference files live alongside this skill:

- [reference/verb-cheatsheet.md](reference/verb-cheatsheet.md) — Taskfile verb decision tree with example invocations and failure modes.
- [reference/instance-template.yaml](reference/instance-template.yaml) — fillable skeleton for `lima/instances/<name>.yaml`.
- [reference/cloud-init-recipes.md](reference/cloud-init-recipes.md) — patterns for packages, services, users, networking inside the guest.

## The control plane

```
User → Claude (this skill) → edit Git-tracked files → task <verb> → Lima → cloud-init → VM
```

Lima always orchestrates the VM. The `vmType:` field in the Lima YAML selects the hypervisor backend (`qemu` for snapshots, `vz` for speed). Lima itself is unchanged either way.

## Hard rules — never break these

1. **Git-tracked files are the source of truth.** Every state-affecting change must appear as a diff in `lima/instances/`, `cloud-init/`, `lima/templates/`, or `Taskfile.yml`. Never make a change that lives only in a running VM.
2. **Do not configure VMs over SSH except for explicit human-requested troubleshooting.** SSH-driven changes leave no Git audit trail and cannot be reproduced by `task rebuild`. The single sanctioned exception is `task upgrade VM=<name>`, which runs `apt-get dist-upgrade` in the guest — narrow scope (package versions only, no config or new packages), so the source of truth in `cloud-init/<vm>.yaml` remains authoritative.
3. **Use Taskfile verbs for normal lifecycle operations.** They are the preferred API. 13 lifecycle verbs + 7 helper verbs (`list`, `logs`, `doctor`, `ip`, `ssh-config`, `cp`, `prune-cache`) — see the cheat sheet for the full set. Anything that creates, mutates, or deletes state must go through `task`. Raw `limactl` calls are allowed only when no `task` verb covers them; prefer the verb when it does.
4. **Validate before any destructive operation.** `task create` and `task rebuild` run `validate.sh` automatically. If you call `limactl` directly (which you should avoid), you bypass this safety.
5. **Leave failed VMs intact.** Never auto-destroy a VM after a failed `create` / `rebuild` / `wait-for-ssh`. The user inspects, then decides.
6. **Do not bypass interactive prompts.** Tasks `destroy`, `rebuild`, `revert`, `delete-snapshot` use Taskfile's `prompt:` field. If you invoke them non-interactively, you will hang on the prompt — that is by design. Propose the action; the human confirms. The user may run `task --yes <verb>` themselves; you may not.
7. **Do not install workload packages unless the user explicitly asks.** The base template is intentionally bare.
8. **Do not create Ansible structure, CI configuration, Git hooks, or Makefiles.** The repo is intentionally limited to Lima YAML + cloud-init YAML + Taskfile + a small `scripts/` dir. If you think a problem needs Ansible / Helm / Pulumi / CI, surface that as a question first — adding any of them is a spec change.
9. **cloud-init files live under `cloud-init/`.** Lima YAML references them by relative path from the repo root. `validate.sh` greps for these references and fails on missing files.
10. **One VM equals one instance file.** `lima/instances/<vm-name>.yaml`. No generators that produce instance files from another source.
11. **Every per-VM cloud-init MUST carry the zram + swap baseline.** `systemd-zram-generator` package, `/etc/systemd/zram-generator.conf` writing `zram-size = ram / 2`, `compression-algorithm = zstd`, `swap-priority = 100`, plus a 4 GiB `/swapfile` at priority 10 in `/etc/fstab`. The exact block is in [reference/cloud-init-recipes.md](reference/cloud-init-recipes.md) "Skeleton". Lima provision drop-ins do not merge cloud-init files; duplication across per-VM files is intentional.
12. **`cloud-init/base.yaml` is a documentation snippet, not an auto-applied baseline.** It records the canonical zram/swap stanza for humans and agents to copy into per-VM cloud-init files. It is **not** referenced by any instance YAML and is **not** loaded by Lima. Do not assume any VM picks it up automatically; per-VM files must repeat the directives (see rule #11).
13. **Every per-VM cloud-init for a `vmType: qemu` VM MUST install and enable `qemu-guest-agent`.** Add `qemu-guest-agent` under `packages:` and `systemctl enable --now qemu-guest-agent` under `runcmd:`. The agent provides the QEMU host↔guest channel that Lima and `qemu-img`-based snapshot tooling rely on for graceful shutdown, file-system freeze before snapshot, and out-of-band command execution. **Omit both directives on `vmType: vz` VMs** — Apple Virtualization.framework does not use the QEMU guest agent and the package would just sit idle.
14. **Every per-VM cloud-init for a non-Ubuntu `vmType: vz` VM MUST include the vz NIC fallback DHCP config.** Drop in `/etc/systemd/network/10-lima-en.network` matching `en*` with `DHCP=yes`, plus `systemctl enable --now systemd-networkd` and `systemctl restart systemd-networkd` under `runcmd:`. The exact block is in [reference/cloud-init-recipes.md](reference/cloud-init-recipes.md) "vz NIC fallback DHCP". Reason: Lima's vz backend always exposes `enp0s1` as the host control-plane NIC, but only Ubuntu cloud images honour the netplan cidata Lima injects to bring it up. Without this drop-in, non-Ubuntu vz images (Kali, Debian genericcloud, Fedora cloud, AlmaLinux, etc.) leave `enp0s1` down — guest never gets an IP, Lima cannot SSH, `task create` fails with `Failed to wait for guest SSH server`. **Omit on Ubuntu vz VMs** — Lima's injected netplan already handles it; layering another manager just produces noisy logs.

## How to make any change — the canonical loop

1. **Identify the layer.** See the decision matrix below. Edit one of:
   - `lima/instances/<name>.yaml` — VM hardware, mounts, networking, port forwards, vmType.
   - `cloud-init/<name>.yaml` — packages, services, users, in-guest config files, in-guest network (netplan).
   - `lima/templates/ubuntu-base.yaml` — defaults that apply repo-wide. Touch sparingly.
2. **Run `task validate`.** Catch syntax errors and missing references before any VM operation.
3. **Apply the change using the lightest method possible — always prefer faster over thorough:**
   - New VM → `task create VM=<name>`.
   - **Live (no stop)** — in-guest-only changes that don't require Lima to re-read config: run the targeted command inside the guest via `limactl shell <name> -- <cmd>` (e.g. `systemctl restart foo`, `netplan apply`). Still commit the change to the cloud-init YAML first so Git remains the source of truth.
   - **Stop + start** — any change that only requires Lima to re-read the instance YAML: `task stop VM=<name>` then `task start VM=<name>`. Use for: cpus, memory, disk, portForwards, mounts, networks, vmType. Do NOT rebuild for these.
   - **Rebuild** — only when in-guest provisioning must re-run from scratch (new packages, write_files, runcmd additions that cannot be applied live). `task rebuild VM=<name>`.
4. **Verify.** `task info VM=<name>` and a targeted `limactl shell <name> -- <check command>`.
5. **Snapshot before risky in-VM operations.** `task snapshot VM=<name> NAME=<tag>` then `task --yes revert` if it goes wrong. Snapshots only work on `vmType: qemu` VMs; on `vz` they fail with `unimplemented`.

## Decision matrix — where the change goes

Choose the **lightest** method: live > stop+start > rebuild.

### Live — apply without stopping the VM

| Want to change | How |
|---|---|
| Restart / reload a service | `limactl shell <name> -- sudo systemctl restart <unit>` |
| Apply netplan config already written to guest | `limactl shell <name> -- sudo netplan apply` |
| Run an arbitrary in-guest command | `limactl shell <name> -- <cmd>` |

Always commit the corresponding change to `cloud-init/<name>.yaml` first so Git stays the source of truth. The live command makes it take effect immediately without waiting for a rebuild.

### Stop + start — edit instance YAML, then restart

| Want to change | File | Method |
|---|---|---|
| CPU count | `lima/instances/<name>.yaml` `cpus:` | `task stop VM=<name>` + `task start VM=<name>` |
| RAM | `lima/instances/<name>.yaml` `memory:` | stop + start |
| Disk size | `lima/instances/<name>.yaml` `disk:` | stop + start |
| Host port forward | `lima/instances/<name>.yaml` `portForwards:` | stop + start |
| Host directory mount | `lima/instances/<name>.yaml` `mounts:` | stop + start |
| Switch VM-side network | `lima/instances/<name>.yaml` `networks:` | stop + start |
| Switch vmType | `lima/instances/<name>.yaml` `vmType:` | stop + start |

### Rebuild — full VM destroy + re-provision (slow; use only when required)

| Want to change | File | Why rebuild |
|---|---|---|
| Install new package | `cloud-init/<name>.yaml` `packages:` | apt must run inside guest |
| Write a new config file at first boot | `cloud-init/<name>.yaml` `write_files:` | file did not exist; cannot apply live |
| Add user / SSH key | `cloud-init/<name>.yaml` `users:` | useradd runs at provision time |
| Enable a new systemd unit at boot | `cloud-init/<name>.yaml` `runcmd:` | unit not yet installed |
| Prove the repo IS the truth | any | full reproduction check |

> **Note:** For `write_files:` changes to files that already exist in the guest, prefer the live method: write the file via `limactl shell` then commit the YAML. Use rebuild only when you need a clean-slate proof.

### Read-only / utility

| Want to do | Method |
|---|---|
| Diagnose first-boot failure | `task logs VM=<name>` |
| Verify host setup | `task doctor` |
| List VMs | `task list` |
| Get VM IPs | `task ip VM=<name>` |
| Wire up VSCode / JetBrains SSH | `task ssh-config VM=<name>` |
| Copy file host↔guest | `task cp SRC=… DST=…` |
| Reclaim Lima image cache | `task prune-cache` |
| Test risky in-guest change | `task snapshot VM=<name> NAME=pre` → hack → `task --yes revert` if bad |

## vmType decision

The base template defaults to `vmType: qemu` so snapshots work. When a VM does not need snapshots, override per-instance for substantially faster boot and I/O.

| Need | `vmType: qemu` | `vmType: vz` |
|---|---|---|
| Snapshot / revert / delete-snapshot | ✅ works | ❌ `fatal: unimplemented` (Apple Virtualization.framework limitation, not Lima's) |
| Boot speed | slower (~3-5×) | faster |
| Disk I/O | ~50–70% of native | near-native via Apple virtio |
| Network throughput | reduced (user-mode SLIRP); near-native via socket_vmnet | near-native (vmnet) |
| CPU performance | near-native (HVF) | near-native (HVF) |
| `mountType:` recommendation | `reverse-sshfs` (required so QEMU `savevm` is not blocked by virtfs) | omit — defaults to virtiofs (fast) |
| `networks:` recommendation | `lima: shared` (cross-VM visibility on 192.168.105.0/24 — see Cross-VM networking below) | `lima: shared` for cross-VM visibility; vz VMs additionally always carry a built-in user-mode NIC `enp0s1` (192.168.5.x) for Lima's control plane (mandatory, two NICs total). Use `vzNAT: true` only if the VM never needs to reach other Lima VMs. |

When you write an instance file, ask: "does this VM ever need a snapshot?" If yes → qemu. If no → vz. Mixing is fully supported per VM. **Default to vz** — only use qemu when snapshots are explicitly required.

## Cross-VM networking — `lima: shared` and the socket_vmnet prerequisite

Cross-VM visibility (e.g. lab01 reaching upgrade-test-vm1 on a private subnet) requires every VM to attach to the same host bridge. The repo's chosen bridge is **socket_vmnet shared** (Lima's `lima: shared` network), subnet **192.168.105.0/24**.

Host prerequisites — installed once per macOS host:

```bash
brew install socket_vmnet
sudo cp -RL /opt/homebrew/opt/socket_vmnet /opt/socket_vmnet
sudo chown -R root:wheel /opt/socket_vmnet
limactl sudoers > /tmp/lima-sudoers
sudo install -o root -m 0440 /tmp/lima-sudoers /etc/sudoers.d/lima
```

The binary must live at `/opt/socket_vmnet/` because Lima refuses user-writable parent directories (security: prevents binary-swap attacks against a privileged helper). The sudoers grant is narrow (`%everyone` may invoke `socket_vmnet` with specific args — not a general NOPASSWD). Lima orchestrates socket_vmnet's lifecycle itself; do **not** also run `brew services start socket_vmnet` (that would be the right pattern for raw qemu users, but here Lima would race with the daemon).

Why not vzNAT for cross-VM? `vzNAT: true` puts a vz VM on Apple's `bridge100` (192.168.64.0/24 typically) — a different bridge from `lima: shared`. They cannot reach each other. `vzNAT` is only correct for vz VMs that are intentionally isolated from other Lima VMs.

The qemu user-mode network `lima: user-v2` is per-VM SLIRP NAT — VMs on user-v2 cannot see each other or socket_vmnet VMs. Treat `user-v2` as legacy / sandbox-only.

## Cloud-init reference convention

Lima has no native field that consumes external cloud-init YAML files. The repo convention is:

1. The cloud-init file lives at `cloud-init/<name>.yaml` (or under `cloud-init/profiles/<name>.yaml` for shared profiles).
2. **Symlink for path resolution.** Lima resolves `provision: file:` paths relative to the directory containing the Lima YAML and **rejects `../` segments**. The repo therefore ships `lima/instances/cloud-init` as a symlink to `../../cloud-init`. Instance YAML can then reference `cloud-init/<name>.yaml` directly with no traversal, and validate.sh's grep extracts the same substring it would have seen at the repo root.
3. **Drop-in placement.** The instance YAML uses `provision: mode: data` to copy `cloud-init/<name>.yaml` into `/etc/cloud/cloud.cfg.d/99-<name>.cfg` inside the guest. cloud-init's drop-in directory.
4. **Re-run requirement (critical).** Lima's `provision: mode: data` blocks land their file *after* cloud-init has already finished its main first-boot pass. Directives in the drop-in (`write_files:`, `packages:`, `runcmd:`) are NOT auto-processed. To make the drop-in take effect, immediately follow it with a `provision: mode: system` block that:
   - validates the drop-in via `cloud-init schema --config-file <path>`;
   - clears the per-module semaphores in `$(readlink -f /var/lib/cloud/instance)/sem/`;
   - re-runs each needed module via `cloud-init single --name <module> --frequency always --file <path>`.
   See [reference/instance-template.yaml](reference/instance-template.yaml) for the working block.
5. **Why targeted `cloud-init single` over `cloud-init modules --mode=…`.** The full-stage commands also re-run `scripts_per_boot`, which exits non-zero on second invocation because Lima's own per-boot scripts (cidata mount) cannot run twice. `set -e` then aborts the whole block. Targeted `--name` calls avoid that.
6. `validate.sh` greps every Lima YAML for `cloud-init/...yaml` paths and fails if any referenced file does not exist on disk relative to the repo root.

The pattern in [reference/instance-template.yaml](reference/instance-template.yaml) implements all of the above. Use it as the starting point.

Inline cloud-init content embedded directly inside Lima YAML (e.g. via `provision:` blocks containing cloud-config) is **discouraged** — separate files under `cloud-init/` are individually validatable.

### What the drop-in pattern actually buys

- `cloud-init/<name>.yaml` is the single schema-validated source of truth for in-guest configuration.
- Lima's `provision:` block in the instance file is small and stable — the body is always the same re-run script.
- Editing in-guest configuration is a one-file change in `cloud-init/<name>.yaml`. `task rebuild` re-applies it.
- Without the re-run block, only the *file presence* would change inside the guest; nothing in the file would actually take effect.

## Failure protocol

### Tooling / host preflight

1. `limactl: command not found` → `brew install lima` (also installs QEMU dependencies on demand).
2. `task: command not found` → `brew install go-task`.
3. `cloud-init: command not found` on host → fine; `validate.sh` skips schema checks with a warning. Schema still runs inside the guest at first boot.
4. `socket_vmnet: command not found` or `Permission denied` from `limactl start` on a VM with `lima: shared` → run the install block in "Cross-VM networking" below; verify `/opt/socket_vmnet` is owned `root:wheel` and `/etc/sudoers.d/lima` exists.
5. macOS Sequoia+ first run of `limactl` → grant Full Disk Access to your terminal app under System Settings → Privacy & Security, otherwise `limactl start` may hang silently.

### Lifecycle failures

6. Validation fails → fix the file, re-run `task validate`. Do not `--force` anything.
7. `task create` fails after a VM has appeared → leave it. Run `task info VM=<name>` and read `~/.lima/<name>/serial*.log` and `~/.lima/<name>/ha.stderr.log`. Surface findings; ask the user before destroying.
8. `task create` exceeds the default 30-minute timeout → re-run with `CREATE_TIMEOUT=45m task create VM=<name>`. Surface to user that boot scripts are slower than expected; consider trimming cloud-init.
9. After macOS reboot every VM shows `Stopped` in `limactl list` → expected. Lima does not auto-restart VMs; run `task start VM=<name>` for each.
10. After laptop sleep, in-guest clock skewed and TLS / apt failing → `task shell VM=<name>` then `sudo systemctl restart systemd-timesyncd`. Recovery is automatic but slow.

### Snapshot failures

11. Snapshot returns `unimplemented` → the VM is `vmType: vz`. Either change the instance to `qemu` (rebuild) or accept that this VM cannot snapshot.
12. Snapshot returns `Migration is disabled when VirtFS export path … is mounted` → instance is missing `mountType: reverse-sshfs`. Add it; rebuild.
13. After `task revert`, host mount shows `Transport endpoint is not connected` — cosmetic. Run `limactl shell <name>` once to reconnect the SSHFS tunnel. Snapshot data is intact.
14. After `task revert`, `task shell` fails with `Permission denied (publickey)` or host-key warning — Lima's per-VM forwarded SSH port may have changed. `limactl shell <name>` (no `task`) reconnects and rewrites the local SSH config; subsequent `task shell` works.

### Networking failures

15. `apt-get update` hangs in a VM on a corp VPN → vmnet-bridged DNS is being swallowed by the VPN's split-DNS. Either disable VPN, or write `/etc/netplan/60-dns.yaml` with an explicit resolver (`1.1.1.1` / `9.9.9.9`) and `netplan apply`.
16. `task create` of a VM with `portForwards:` shows a macOS firewall prompt → bind the forward to `127.0.0.1` (`hostIP: "127.0.0.1"`) instead of `0.0.0.0` to avoid the prompt and corp-policy denials.
17. Two VMs on `lima: shared` cannot reach each other → confirm both are `lima: shared` (not `vzNAT` and not `user-v2`); `limactl shell <name> -- ip -4 addr show lima0` should show 192.168.105.x on each.

## Anti-patterns — do not do these

- **Editing files inside the VM with `limactl shell`.** Only acceptable for read-only inspection or one-shot debugging that the user explicitly requested. Never persist the change there; encode it in the cloud-init file or instance YAML and rebuild.
- **Calling `limactl` directly when a `task` verb covers it.** Skips validate, skips prompts, skips audit trail.
- **Running `task --yes` on the user's behalf.** The `--yes` flag exists for human use during manual operations. An agent must propose, then wait for the human to confirm.
- **Adding speculative example VMs under `lima/instances/`.** Each file under `lima/instances/` is a real, intentional VM. Do not add demo or scratch instances "for illustration" — delete them when the user is done with them.
- **Embedding secrets in Lima or cloud-init YAML.** Use sops + age (placeholder in `.sops.yaml`) when secrets are needed.
- **Inlining cloud-config inside Lima provision blocks.** Use the `cloud-init/<name>.yaml` + `provision: mode: data` pattern instead so each cloud-init file is independently validatable.
- **Adding new top-level directories or files outside the current layout.** The repo deliberately limits itself to `lima/`, `cloud-init/`, `scripts/`, `Taskfile.yml`, and `README.md`. Do not extend the layout without surfacing a question first.

## Host filesystem mounts — opt-in only

The base template (`lima/templates/ubuntu-base.yaml`) and the per-VM instances ship with **no** `mounts:` block. The host's home directory is **not** exposed to the guest by default, because:

- Anything inside the guest (including misbehaving processes and packages installed via `runcmd:`) can read every file under the mount.
- A wide mount (`~`) leaks SSH keys, browser profiles, secrets, and customer code into the VM.
- Default-on mounts also slow boot (each mount adds an SSHFS handshake under `mountType: reverse-sshfs`).

When a VM legitimately needs host files, opt in **per VM, narrowly, and read-only by default**:

```yaml
# in lima/instances/<vm>.yaml
mounts:
  - location: "~/code/this-project"
    writable: false
```

Edit the instance YAML, run `task validate`, then `task rebuild VM=<name>` to apply. To remove the mount later, delete the block and rebuild again.

A whole-home mount is a deliberate, time-bound exception. Add it only when the user explicitly asks; surface a question first.

## macOS-specific gotchas

These are environment quirks rather than bugs in the repo. Watch for them.

- **VMs do not survive host reboot.** Lima will list them as `Stopped`. Use `task start VM=<name>` to bring each one back. There is no auto-start unless the instance YAML was created with `--auto-start` (not the default here).
- **Sleep / wake skews the in-guest clock.** TLS handshakes and `apt-get` may briefly fail. `systemd-timesyncd` recovers within ~1 minute; force with `sudo systemctl restart systemd-timesyncd` inside the guest.
- **Full Disk Access prompt.** First `limactl start` on macOS Sequoia+ requires Full Disk Access for your terminal app. If `limactl start` hangs without progress, check System Settings.
- **macOS firewall + portForwards.** Binding a forward to `0.0.0.0` triggers a firewall prompt and is often denied on corp-managed Macs. Default to `hostIP: "127.0.0.1"`.
- **VPN split-DNS poisons `lima: shared`.** Some corp VPNs steer the vmnet bridge's DNS through tunnels that drop the response. Symptom: in-guest `apt-get update` hangs. Fix: pin a resolver in `/etc/netplan/60-dns.yaml` (1.1.1.1 / 9.9.9.9) or disable VPN during VM use.
- **Resource oversubscription.** Default per-VM is 4 vCPU + 2 GiB + 30 GiB. Three VMs already commit 12 vCPU and 6 GiB; on an 8-core M-series with other workloads this saturates the scheduler and inflates host fan / battery use. Suggest right-sizing per VM.
- **Cloud image cache grows under `~/Library/Caches/lima/`.** Each Ubuntu base image is ~700 MiB. Old releases are not auto-pruned. `du -sh ~/Library/Caches/lima` to inspect; `rm -rf` files for releases you no longer use (Lima re-downloads on demand).
- **qcow2 snapshots balloon `~/.lima/<name>/diffdisk`.** A snapshot keeps every block written since it was taken. Long-lived snapshots on `vmType: qemu` VMs that see heavy disk churn can grow several GiB. Drop snapshots you do not need with `task delete-snapshot`.
- **Rosetta x86_64 guests are possible but not used here.** vz can run x86_64 Linux via `rosetta: true`. The repo intentionally stays ARM64-only — surface a question before introducing an x86 instance.

## When to surface a question instead of acting

Ask the user before:

- Switching a VM from `qemu` to `vz` or vice versa (it triggers a destroy + recreate; existing snapshots are lost).
- Changing the base template (`lima/templates/ubuntu-base.yaml`) — affects every future VM.
- Adding a new directory to the repo layout.
- Installing workload packages (the base spec keeps this opt-in).
- Adding a new top-level Taskfile verb (the 13-verb surface is intentionally finite).
- Anything outside the 13 lifecycle verbs that affects host or VM state.

## Quick orientation when you start a task in this repo

1. Confirm cwd: `pwd` should end in `linux-ai-lab`. If it ends in `vm-orchestration`, `cd linux-ai-lab` first.
2. `task --list` to remind yourself of the verbs.
3. `task doctor` if anything about the host setup looks suspect (first time on this Mac, after a macOS upgrade, or after `[ERROR]` from `task create`).
4. `ls lima/instances/` and `ls cloud-init/` to see what VMs exist on disk.
5. `task list` to see what is currently running on the host.
6. Open the relevant instance YAML and cloud-init YAML side by side before editing.
7. `task validate` after every YAML edit.
8. After a failed `task create`, `task logs VM=<name>` to read serial / HA logs.

That is the loop. Follow it and the agent's actions remain inspectable, revertible, and auditable through Git diffs alone.
