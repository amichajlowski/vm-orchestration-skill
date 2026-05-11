# cloud-init recipes

Patterns for `cloud-init/<name>.yaml`. The file must start with the literal `#cloud-config` magic marker on the first line (no space after `#` — yamllint is configured to allow this).

These recipes assume the instance YAML drops the file into `/etc/cloud/cloud.cfg.d/99-<name>.cfg` via `provision: mode: data` (see [instance-template.yaml](instance-template.yaml)).

## How the file gets applied

The Lima instance YAML drops this file into `/etc/cloud/cloud.cfg.d/99-<name>.cfg` AND runs an explicit re-run script that calls `cloud-init single --name write_files|package_update_upgrade_install|runcmd|scripts_user --frequency always --file <drop-in>`. Without that re-run, cloud-init has already finished its first-boot pass before Lima copies the file in, so directives below would be ignored. The full working block lives in [instance-template.yaml](instance-template.yaml).

If you only edit `cloud-init/<name>.yaml`, run `task rebuild VM=<name>` to apply. Editing `cloud-init/<name>.yaml` and `task start`-ing without rebuild will **not** re-apply (Lima's `provision:` only fires on first boot of an instance).

## Skeleton

Every per-VM cloud-init file in this repo MUST include the zram + swap baseline below. **VMs with `vmType: qemu`** (the default) MUST also include the `qemu-guest-agent` lines marked `# qemu only`. **VMs with `vmType: vz`** MUST omit those lines (vz uses Apple Virtualization.framework, not QEMU). Lima's provision-drop-in pattern does not merge multiple cloud-init files inside the guest, so each VM carries its own copy of the directives — duplication is intentional and expected.

```yaml
#cloud-config
# cloud-init/<name>.yaml
# Source of truth for in-guest configuration of <name>.

package_update: true
package_upgrade: false        # leave false to avoid surprise reboots / long boots

packages:
  - systemd-zram-generator    # repo-wide baseline: zram swap
  - qemu-guest-agent          # qemu only — host-guest channel; OMIT on vmType: vz

users:
  - default                   # always include the Lima user

write_files:
  # Repo-wide baseline: zram swap = RAM/2, zstd-compressed, highest priority.
  - path: /etc/systemd/zram-generator.conf
    permissions: '0644'
    content: |
      [zram0]
      zram-size = ram / 2
      compression-algorithm = zstd
      swap-priority = 100

runcmd:
  # Repo-wide baseline: 4 GiB on-disk swap file, priority 10 (zram = 100 wins).
  - test -f /swapfile || (fallocate -l 4G /swapfile && chmod 0600 /swapfile && mkswap /swapfile)
  - grep -qE '^/swapfile[[:space:]]' /etc/fstab || echo '/swapfile none swap sw,pri=10 0 0' >> /etc/fstab
  - swapon -a
  - systemctl daemon-reload
  - systemctl start systemd-zram-setup@zram0.service || true
  - systemctl enable --now qemu-guest-agent      # qemu only — OMIT on vmType: vz
  - echo "<name> first boot $(date -u +%FT%TZ)" > /var/log/<name>-bootstrap.log
```

Verify after first boot:
- `swapon --show` should list `/dev/zram0` (priority 100) and `/swapfile` (priority 10).
- On qemu VMs, `systemctl is-active qemu-guest-agent` should return `active`.

## Packages

```yaml
package_update: true
packages:
  - htop
  - jq
  - tmux
  - curl
  - postgresql-client
```

`packages:` runs `apt-get install -y` on Ubuntu (cloud-init picks the right package manager per distro). For non-apt sources (npm, pip, cargo, etc.), use `runcmd:`.

## Files

```yaml
write_files:
  - path: /etc/myservice/config.yaml
    permissions: '0644'
    owner: root:root
    content: |
      bind: 127.0.0.1
      port: 8080
      log_level: info

  - path: /etc/myservice/secret.env
    permissions: '0600'        # secrets get tight perms
    owner: root:root
    defer: true                # write after packages are installed
    content: |
      API_KEY=replace-me-with-sops
```

## Systemd units

Combine `write_files:` (the unit) with `runcmd:` (enable + start):

```yaml
write_files:
  - path: /etc/systemd/system/myservice.service
    permissions: '0644'
    content: |
      [Unit]
      Description=My service
      After=network-online.target
      Wants=network-online.target

      [Service]
      Type=simple
      ExecStart=/usr/local/bin/myservice --config /etc/myservice/config.yaml
      Restart=on-failure
      User=myservice
      Group=myservice

      [Install]
      WantedBy=multi-user.target

runcmd:
  - systemctl daemon-reload
  - systemctl enable --now myservice.service
```

For one-off jobs that don't need a unit, use `runcmd:` directly. For oneshot units that should run only on first boot, prefer `bootcmd:` (runs every boot, very early) or `runcmd:` (runs once, late in cloud-init).

### Gotcha: `%` in unit `ExecStart` is a systemd specifier

systemd parses `%` sequences (e.g. `%F`, `%T`, `%i`, `%n`) as specifiers BEFORE the shell sees them. If your unit body uses `date` format strings like `+%FT%TZ`, escape each `%` as `%%`:

```ini
ExecStart=/bin/sh -c 'echo "active at $(date -u +%%FT%%TZ)" >> /var/log/foo.log'
```

Without the escape, systemd refuses the unit with `Failed to resolve unit specifiers ... Invalid slot` and the unit will not start. `systemd-analyze verify /etc/systemd/system/foo.service` surfaces the exact line.

## Users + SSH keys

```yaml
users:
  - default                                    # required: keep the Lima user
  - name: deploy
    groups: [sudo, docker]
    shell: /bin/bash
    sudo: ['ALL=(ALL) NOPASSWD:ALL']
    lock_passwd: true
    ssh_authorized_keys:
      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... ops@example.com
```

`lock_passwd: true` disables password auth entirely (only SSH key login). Always pair with at least one key.

## In-guest networking (extra interfaces, DNS, routes)

cloud-init manages network on first boot via netplan on Ubuntu. For tweaks:

```yaml
write_files:
  - path: /etc/netplan/60-extra.yaml
    permissions: '0600'
    content: |
      network:
        version: 2
        ethernets:
          eth1:
            dhcp4: true
            nameservers:
              addresses: [1.1.1.1, 9.9.9.9]
              search: [example.lan]

runcmd:
  - netplan apply
```

Note: extra interfaces must also be attached at the Lima level via the instance YAML's `networks:` block — cloud-init only configures interfaces that exist.

### vz NIC fallback DHCP (mandatory for non-Ubuntu `vmType: vz` images)

Lima's `vmType: vz` always attaches a built-in virtio NIC named `enp0s1` for the host control plane. Ubuntu cloud images bring it up automatically via the netplan config Lima injects through cidata. Other distros (Kali, Debian-genericcloud, Fedora cloud, AlmaLinux, etc.) may ignore that cidata netplan or not ship netplan at all, leaving `enp0s1` down — guest gets no IP, Lima cannot SSH, `task create` times out.

The reliable fix is a distro-agnostic `systemd-networkd` drop-in that DHCPs every `en*` interface. systemd-networkd is present on every modern systemd distro; if a NetworkManager-only image is in use, this unit is harmless (NM owns the interface first) but you should add the equivalent NM connection instead.

Add to every per-VM cloud-init for non-Ubuntu vz images:

```yaml
write_files:
  - path: /etc/systemd/network/10-lima-en.network
    permissions: '0644'
    content: |
      [Match]
      Name=en*

      [Network]
      DHCP=yes

runcmd:
  - systemctl enable --now systemd-networkd
  - systemctl restart systemd-networkd
```

This config covers both the vz user-mode NIC `enp0s1` (192.168.5.x, Lima control plane) and any extra NIC attached via `networks:` (`lima: shared` → `lima0`, `vzNAT: true` → second `enp0sX`). Omit on Ubuntu vz VMs — Lima's injected netplan already handles it and a second manager just produces noisy logs.

## Time + timezone + locale

```yaml
timezone: UTC
locale: en_US.UTF-8

runcmd:
  - timedatectl set-timezone UTC
  - localectl set-locale LANG=en_US.UTF-8
```

## Static hostname

Lima sets the hostname to `lima-<instance-name>` by default. To override:

```yaml
preserve_hostname: false
hostname: appserver
fqdn: appserver.lab.local
```

## Conditional / ordered boot logic

`runcmd:` runs strictly in order, so chain dependencies:

```yaml
runcmd:
  # 1. baseline
  - apt-get install -y --no-install-recommends ca-certificates curl
  # 2. install something via vendor script
  - curl -fsSL https://get.docker.com | sh
  # 3. configure once installed
  - usermod -aG docker ${USER:-ubuntu}
  # 4. start last
  - systemctl enable --now docker
```

For things that need the package state, use `runcmd:` (after `packages:`). For things that must run very early (kernel modules, sysctl), use `bootcmd:`.

## Idempotence

cloud-init runs once per boot by default. To re-apply after editing a cloud-init file without `task rebuild`:

```bash
limactl shell <name> -- sudo cloud-init clean --logs
limactl shell <name> -- sudo cloud-init init --local
limactl shell <name> -- sudo cloud-init init
limactl shell <name> -- sudo cloud-init modules --mode=config
limactl shell <name> -- sudo cloud-init modules --mode=final
```

This is fine for fast iteration. For the canonical reproducibility check, prefer `task rebuild VM=<name>`.

## Validation

If `cloud-init` is installed on the host, `validate.sh` runs:

```bash
cloud-init schema --config-file cloud-init/<name>.yaml
```

on every file under `cloud-init/` and `cloud-init/examples/`. cloud-init is not in Homebrew on macOS, so this check is skipped on the host with a warning. The same schema check still runs inside the guest at first boot — failures appear in `/var/log/cloud-init.log` and `/var/log/cloud-init-output.log`.

To debug:

```bash
limactl shell <name> -- sudo tail -100 /var/log/cloud-init-output.log
limactl shell <name> -- sudo cat /var/log/cloud-init.log
```

## Anti-patterns

- **Embedding cloud-init content inline in `lima/instances/*.yaml` provision blocks.** Keep cloud-init in a separate file under `cloud-init/` so each file is independently schema-validatable.
- **Plaintext secrets in `cloud-init/<name>.yaml`.** Use sops + age (placeholder lives in `.sops.yaml`). At minimum, place secrets in a separate file with tight `permissions: '0600'`.
- **`apt-get` in `bootcmd:`.** bootcmd runs before networking is fully ready on some configurations. Use `packages:` or `runcmd:`.
- **Forgetting `users: - default`.** Without it, Lima's user is removed and `limactl shell` breaks.
- **Long `package_upgrade: true` runs on first boot.** Adds 5-15 minutes per VM and can race with other apt operations. Leave it `false` unless explicitly required.
