# AGENTS.md — `nixos-min`

Single-host flake for **`min`**, the public-facing Linode that serves
`jameshollowell.com`.

> **`INVENTORY.md` is deliberately NOT in this repo** (see `.gitignore`). It
> records the Ubuntu host this replaces -- private addressing, tailnet
> topology, and where every secret was found -- and is kept locally alongside
> this checkout. References to it below point at that local copy. Read it
> first; it carries the reasoning behind every keep/drop decision here.

**This host does not exist yet.** The config builds, but nothing has been
deployed. See "Cutover" below.

## Layout

Flat, one file per concern, mirroring `nixos-media`. Every module is listed
explicitly in `flake.nix` — there is no auto-import.

| File | Concern |
|---|---|
| `configuration.nix` | hostname, GRUB, `stateVersion` |
| `hardware.nix` | virtio guest, serial console for LISH |
| `disko.nix` | **destroys the disk** — read it before any install |
| `net.nix` | networkd, nftables, tailnet-only SSH, journal cap |
| `memory.nix` | zram + swapfile + earlyoom |
| `reverse-proxy.nix` | nginx, ACME DNS-01, all four vhosts |
| `matrix.nix` | Dendrite + PostgreSQL |
| `owntracks.nix` | hand-written unit (no upstream module exists) |
| `photos.nix` | `immich-public-proxy` |
| `backup.nix` | restic over SFTP to the NAS |
| `alerts.nix` | `OnFailure=` → email |
| `secrets/` | agenix rules + min-specific `.age` files |

## Deploying

Same as `nixos-media`: on the host, from a checkout.

```
nh os build .      # always build before switching
nh os switch .
```

The trailing `.` matters — a bare `nh os switch` deploys the last *pushed*
commit, not your working tree. `programs.nh.flake` is set to
`github:allout58-infra/nixos-min`.

`nh os switch` can exit non-zero after activation but before setting the boot
default; verify `/run/current-system` equals
`/nix/var/nix/profiles/system` afterwards.

### Cross-repo coupling

`nixos-common` is consumed as a **remote GitHub input**. Edits there have no
effect here until they are committed, pushed, and `nix flake lock
--update-input nixos-common` is run. To test local edits without pushing:

```
nix flake check --override-input nixos-common ../nixos-common
```

Note that `nix flake lock` will refuse to write a lock file with that override
("unlocked input"); use it for checks and builds only.

## Things that will bite you

- **`disko.nix` wipes `/dev/sda`.** nixos-anywhere runs it unattended. There is
  only one disk in the layout, so the device name is the only thing that can be
  wrong — which is exactly why it is worth re-reading before every install.

- **Do not set `boot.loader.grub.device`.** disko already derives
  `boot.loader.grub.devices` from the EF02 partition; setting both fails with
  `You cannot have duplicated devices in mirroredBoots`.

- **Dendrite's per-component databases must stay pinned.** The nixpkgs module
  defaults each component to its own SQLite file (`file:roomserver.db`, …), and
  in Dendrite a per-component `connection_string` **overrides** the global one.
  Leaving the defaults alone gives you a working, *empty* homeserver that
  silently ignores the restored PostgreSQL database. All ten are set explicitly
  in `matrix.nix`; verify with:
  ```
  grep -c "file:" $(grep -oE '/nix/store/[a-z0-9]+-dendrite.yaml' \
    /etc/systemd/system/dendrite.service | head -1)   # must be 0
  ```
  (nixpkgs also defaults `app_service_api` to `file:federationapi.db` — a
  copy-paste in the module, and another reason not to trust the defaults.)

- **restic must back up `/var/lib/private/...`, not `/var/lib/...`.** Both
  `dendrite` and `owntracks-recorder` run `DynamicUser=true`, which puts their
  state under `/var/lib/private/<name>` and leaves `/var/lib/<name>` as a
  symlink. restic archives the symlink rather than following it, so the
  friendly path backs up nothing. (Same trap documented in
  `nixos-media/AGENTS.md`.)

- **`ot-recorder`'s flag is `--storage`, not `--storagedir`**, and `--doc-root`
  already defaults to the package's own `htdocs` — an earlier draft of this
  repo guessed `$out/share/owntracks/recorder/htdocs`, which does not exist and
  which *builds fine* while 404ing the entire UI at runtime. Configuration here
  goes through `OTR_*` environment variables, which is the recorder's native
  interface; `ot-recorder --variables` prints what it actually resolved.

- **Backups depend on a machine you do not control.** `arrs` is the only node
  on the tailnet advertising `192.168.0.0/16`. If it reboots, `min` loses the
  NAS and restic fails. That is why `alerts.nix` exists.

- **`photos.` depends on MagicDNS.** `immich-public-proxy` resolves
  `nixos-media` through Tailscale. If photos 502s, check `tailscale status`
  and MagicDNS before anything else.

## Style

- `alejandra`, declared as the flake `formatter`. Run it manually.
- `extraConfig` is used in exactly **five** places, each because the option in
  question has no typed NixOS equivalent (checked, not assumed):
  `reverse-proxy.nix` × 3 (two well-known locations needing a `Content-Type`
  header, one `client_max_body_size`), `net.nix` × 1 (`SystemMaxUse` — the
  journald module exposes only `storage`, `rateLimit*`, `forwardToSyslog` and
  friends, with no size cap), and `hardware.nix` × 1 (GRUB serial console for
  LISH). Everything else uses typed options — keep it that way.
- No containers. Every service is a native module or a hand-written unit. If
  something new genuinely needs a container, prefer Podman Quadlets; note that
  nixpkgs has **no** Quadlet module (verified on 25.11, 26.05 and unstable), so
  that would mean a new flake input (`SEIAROTg/quadlet-nix`, which has no
  tagged releases).

## Deliberate decisions — don't re-litigate without asking

- **nixpkgs is pinned to `nixos-26.05`, not `nixos-unstable`.** This host is
  internet-facing. `nixos-hosts` tracks unstable; that is a laptop. Note also
  that `nixos-25.11` is **EOL** (final commit 2026-06-30) and `nixos-hosts`
  currently pins its `nixpkgs-stable` to exactly that dead commit.
- **`stateVersion = "26.05"`**, not the `"24.05"` copied across the rest of the
  fleet. This is a fresh install; claiming an older release would select stale
  defaults, including PostgreSQL's major version.
- **Authelia was dropped, not ported.** It guarded nothing — see the local
  `INVENTORY.md` §3. `track.` keeps HTTP basic auth, with rotated credentials.
- **Dendrite stays, despite upstream being in maintenance mode** (no release in
  ~15 months, still beta, no MSC4186/MSC3861 so Element X will not work
  properly). There is no supported Dendrite→Synapse migration and switching
  would abandon the room history.
- **Dendrite listens on `:8008`, not loopback.** Its NixOS module has no
  bind-address option. The firewall confines it: `net.nix` opens 80/443
  publicly and nothing else, so 8008 is reachable only over `tailscale0`.
- **ACME uses DNS-01, not TLS-ALPN-01** like the old Traefik. This is what lets
  the new instance hold valid certificates *before* the IP swap.
- **SSH is tailnet-only, enforced by the firewall rather than
  `listenAddresses`.** Binding sshd to the tailnet address would make it
  dependent on tailscaled having assigned that address first — a boot-order
  race on a box whose only other door is a serial console.
- **`brandiOTRC.html` is deliberately not in this repo.** It embeds a plaintext
  MQTT password in a base64 config payload.

## Cutover

The runbook lives in the local `INVENTORY.md` §9 plus the plan this repo was
written from. Short version, and the order matters:

1. Back up the old host and **verify a restore** — it has no backups today.
2. Provision a 2 GB Linode **in the same datacenter** (the IP swap requires it);
   set its configuration profile to **GRUB 2**.
3. `nixos-anywhere` install from this flake.
4. Add the new host key to `nixos-common/secrets/secret-inputs.nix` and
   `allSystems`, then rekey — including `restic-repo-password.age`, which is
   currently encrypted only to `nix-media` and the user keys.
5. Replace the four placeholder secrets in `secrets/` with real values, and
   create `fastmail-smtp.age` (a Fastmail SMTP app password, used by
   `alerts.nix`; it does not exist yet, so the config will not evaluate
   until it does).
   **The Dendrite signing key must be the migrated `matrix-key.pem`.**
6. Create the `restic` user on the TrueNAS box; `restic init`; back up; restore
   a file.
7. Verify on the temporary IP: certificates issued, `photos.` resolves
   `nixos-media` over MagicDNS, and Dendrite serves `/_matrix/key/v2/server`
   returning **key id `ed25519:UJumYz`** / public key
   `k/VngoToj7JT7SHtxhAmXCom6pPLPoaueJTKGz6Rs1Y`. A different key means the
   signing key was not migrated and federation will silently break.
8. Restore the `dendrite` database; confirm rooms and history.
9. Rename the old tailnet node to `min-old`; the new box joins as `min`.
10. **Linode IP swap.** Then run the Matrix federation tester.
11. Rollback, if needed, is swapping the IP back.
12. Delete the old instance after ~2 clean weeks including a verified restore.
