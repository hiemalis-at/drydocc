---
name: podman-quadlets
description: Render rootless podman + systemd user quadlets from a use-case spec, following drydocc conventions. Use when creating, modifying, or auditing containers, networks, or volumes on a node.
compatibility: Runs inside a drydocc fork; needs a shell.
metadata:
  skillset: drydocc
  requires: conventions secrets
---

# `drydocc` Podman Quadlets

`drydocc` runs containers under rootless podman as the `doccap` user, with
lifetime managed by **systemd user quadlets**. This skill documents the
conventions all use-case quadlets must follow.

## File locations

Quadlets exist only on the node — never in git:

`~/.config/containers/systemd/<slug>-<name>.{container,network,build}`

The source of truth is the `spec:` block in
`nodes/<node>/use-cases/<slug>.md`. The render function below is a pure
function `spec → {filename: ini-text}`. `/audit-use-case` re-renders it and
diffs the result against the on-disk quadlets to detect drift.

The on-node filenames are prefixed with the use-case slug to make
ownership obvious in `ls`.

## Naming

- Container unit: `<slug>-<role>.container` → `<slug>-<role>.service` at
  runtime (systemd derives the service name).
- Network: `<slug>-<purpose>.network` → unit `<slug>-<purpose>-network.service`.
- Volume: `<slug>-<volume>.volume` → unit `<slug>-<volume>-volume.service`.
- Built image: `<slug>-<image>.build` → unit `<slug>-<image>-build.service`.

Names listed in the use-case doc frontmatter (`containers:`, `networks:`,
`volumes:`) MUST match these patterns.

**Ownership is the exact declared name, never the slug prefix.** A use-case
owns exactly the artifacts its doc declares: one quadlet per `spec.containers`,
`spec.networks` and `spec.images` key, one script/service/timer per `spec.jobs`
key (§ "Jobs"), and the podman container/network names above. The prefix makes
ownership obvious in `ls`, but it is not a selector: when one slug is another
plus `-…` (`app` and `app-worker`), the shorter slug's prefix also matches the
longer one's files — and `<slug>-<name>` is not even injective: slug `app`
with container `worker-db` and slug `app-worker` with container `db` both
render `app-worker-db.container`. Therefore:

- Every read or removal enumerates the exact names from the doc — never a
  `<slug>-*` glob or a bare `name=^<slug>-` filter as an ownership selector.
- A sweep for *undeclared* artifacts (audit findings, the rebuild-absence
  probe, rebuild triage) may collect `<slug>-*` candidates, but drops every
  candidate another non-retired use-case on the node declares — quadlet and
  job file names, podman container and network names alike.
- Two non-retired slugs on a node MUST NOT be prefix-related (one equals the
  other plus `-…`). `validate_use_case` reports it, `/create-use-case` refuses
  it; the remedy is to retire and re-create one under a non-conflicting slug.
  This also makes a rendered-name collision between two docs impossible.

## Lingering

After `/bootstrap-node`, `loginctl enable-linger doccap` is run so the
doccap user's systemd instance survives logout. Without this, quadlets
stop when the admin's ssh session ends.

## Reload procedure

After writing or modifying any quadlet file:

```bash
systemctl --user daemon-reload
systemctl --user start <slug>-<role>.service
```

Units rendered from quadlets are **generated**, and systemd refuses to
`enable` or `disable` a generated unit (`Unit … is transient or generated`) —
`enable --now` therefore fails before it starts anything. Start-at-boot comes
from the quadlet's own `[Install] WantedBy=default.target`, which the generator
honours on every `daemon-reload`. So:

- bring a unit up with `start` (or `restart`), never `enable`;
- take it down with `stop`, never `disable`; to keep it from returning at the
  next boot, remove its quadlet file and `daemon-reload`.

This applies only to quadlet-generated units. Ordinary unit files a skill
writes under `~/.config/systemd/user/` (backup, maintenance, and telemetry
timers) are enabled and disabled normally.

## EnvironmentFile

Quadlets that need secrets reference them with:

```ini
[Container]
EnvironmentFile=/etc/drydocc/secrets/<slug>.env
```

See `secrets` for how that file gets written.

## Networking

Default to a per-use-case network:

```ini
[Network]
NetworkName=<slug>-net
```

Cross-use-case networking is rare and requires explicit declaration in
both use-case docs' `depends_on`.

A container may join several of the use-case's networks (`networks:`), e.g.
an internal one to its peers plus one with outbound access.

**Host network** (`network: host`) is for a service that cannot sit behind
podman's port forwarding: a relay that binds a large port range on demand, or
a server that must see the real client address (a mail server scoring
senders, a reverse proxy rate-limiting clients). Rootless port forwarding
hides that address. The container then shares the node's network stack:

- it publishes nothing (`ports:` under the container is refused), because its
  sockets already are the node's;
- the ports it binds are declared in `listens:` (`"25/tcp"`, `"3478/udp"`).
  They feed § "Privileged ports" and the audit's listening check;
- whatever must be reachable from outside still goes in the document's
  top-level `ports:`, which drives the firewall exactly as for any other
  use-case;
- it has no network unit, no `networks`, and no `aliases`.

## Privileged ports

Rootless podman publishes a port as the unprivileged `doccap` user, and the
kernel refuses an unprivileged bind below
`net.ipv4.ip_unprivileged_port_start` (1024 by default; the setting covers
IPv6 too). A `PublishPort=443:443/tcp` therefore fails at container start
unless the floor is at or below 443.

**Goal.** Before any container that binds a host port is started, the
node's floor is at or below the lowest host port that container binds. That
is the number before the container port in a `ports:` entry
(`"443:443/tcp"` → 443; `"127.0.0.1:53:53/udp"` → 53), and for a
host-network container each `listens:` entry (`"25/tcp"` → 25; a range
counts by its low end).

```bash
LOWEST=<lowest host port across spec.containers.*.ports and spec.containers.*.listens>
FLOOR=$(sysctl -n net.ipv4.ip_unprivileged_port_start)
if [ "$LOWEST" -lt "$FLOOR" ]; then
  printf 'net.ipv4.ip_unprivileged_port_start=%s\n' "$LOWEST" \
    | sudo install -m 644 /dev/stdin /etc/sysctl.d/99-drydocc-unprivileged-ports.conf
  sudo sysctl -p /etc/sysctl.d/99-drydocc-unprivileged-ports.conf
fi
```

Rules:

- **Only ever lower it, and only as far as a declared port needs.** Never
  raise it: another use-case on the node may depend on the current floor.
  `/remove-use-case` leaves it alone for the same reason.
- **Persist it.** The drop-in under `/etc/sysctl.d/` survives a reboot; the
  `99-` prefix sorts it after distribution defaults so it wins.
- **Say what it costs.** Any unprivileged process on the node may then bind
  ports at or above the new floor. On a single-responsibility node that runs
  only `doccap`'s services this is the standard rootless trade-off, but the
  admin is told before it happens: list the change in the confirmation the
  calling command already shows.
- **Verification.** `sysctl -n net.ipv4.ip_unprivileged_port_start` is at or
  below `$LOWEST` afterwards. Journal the old and new values.

## Logs

Use journald (the systemd default). Inspect with:

```bash
journalctl --user -u <slug>-<role>.service -f
```

## Render from spec

The render function is a pure mapping `spec → {filename: ini-text}`. It is
called by `/apply-use-case` (first apply, greenfield or adoption),
`/modify-use-case` (re-render after a change), and `/audit-use-case` (re-render
in memory, to compare against what is on disk). `/create-use-case` authors the
document and delegates the apply; it renders nothing.

**Where the renderer lives.** The renderer is committed once, at
`scripts/drydocc/render.py`, and reached through `render_quadlets`,
`diff_quadlets` and `audit_probe_run` (§ "The drydocc tools" below). The
mapping below is the contract that renderer implements. Its one
distro-specific choice, whether mounts carry the relabel option, is the
agent's (the `Z` option below); every other cross-distro adjustment is the
agent's to work out per run, too.

### `<slug>-<container>.container` (one per `spec.containers.*`)

```ini
[Unit]
Description=<slug>/<container> (drydocc)
After=<slug>-<network>-network.service <slug>-<dep>.service ...
Requires=<slug>-<network>-network.service <slug>-<dep>.service ...

[Container]
Image=<spec.image>                         # or <slug>-<spec.build>.build for a built image
ContainerName=<slug>-<container>
Network=<slug>-<net>.network               # one per spec.network / spec.networks entry; Network=host for network: host
HostName=<spec.hostname>                   # only if set
User=<spec.user>                           # only if set
AddCapability=<cap> <cap> ...              # only if cap_add is non-empty, space-joined in declared order
EnvironmentFile=<spec.env_from>            # only if env_from is set
Environment=KEY=VAL                        # one line per spec.env entry
Volume=<source>:<target>[:<opts>]           # one per mount; <source> below
PublishPort=[<addr>:]<host>:<container>/<proto>   # one per port, verbatim
HealthCmd=<healthcheck.cmd>                # the five Health* lines only if healthcheck is set,
HealthInterval=<healthcheck.interval>      #   each only if its field is set
HealthTimeout=<healthcheck.timeout>
HealthRetries=<healthcheck.retries>
HealthStartPeriod=<healthcheck.start_period>
PodmanArgs=--entrypoint=<spec.entrypoint>  # only if set
PodmanArgs=--network-alias=<alias>         # one per aliases entry
Exec=<spec.exec>                           # only if non-empty

[Service]
Restart=<spec.restart or on-failure>
TimeoutStartSec=<spec.start_timeout>       # only if set
MemoryMax=<spec.resources.memory_max>       # the resources lines, fixed order, each only if its key is set:
MemoryHigh=<spec.resources.memory_high>     #   memory_* render as plain bytes (4.5GiB -> 4831838208;
MemorySwapMax=<spec.resources.memory_swap_max>  # infinity stays "infinity"); cpus renders as
CPUQuota=<round(spec.resources.cpus*100)>%     #   CPUQuota=<round(cpus*100)>% (single %, see Rules), cpu_weight as
CPUWeight=<spec.resources.cpu_weight>       #   CPUWeight=

[Install]
WantedBy=default.target
```

A container with `oneshot: true` is started only by a job (§ "Jobs"), never
at boot. Its `[Service]` section is `Type=oneshot` followed by the optional
`TimeoutStartSec=` line and any `resources` lines, with no `Restart=` line,
and it has **no `[Install]` section**. Everything in `[Unit]` and
`[Container]` renders as for any other container.

Keys are emitted in exactly the order above, and a key whose field is unset
emits no line. That keeps the render byte-identical for documents that use
none of the optional keys, and keeps the audit's diff stable.

Rules:
- Every value taken from the document is written with each `%` doubled
  (`%%`). systemd expands `%` specifiers in unit files, and the quadlet
  generator passes these values into the service it generates, so an
  undoubled `date +%s` in `exec` would run as `date +<the user's shell>`. The
  container still receives a single `%`. The one exception is renderer-
  generated syntax, not a document value: the `%` in `CPUQuota=<n>%` is the
  directive's own percentage sign, and `CPUQuota`'s parser runs no specifier
  expansion — it takes the sign literally, so `CPUQuota=50%%` is rejected as
  an invalid quota and the quota is silently left unlimited, while
  `CPUQuota=50%` applies. It therefore renders single, undoubled.
- `depends_on` entries are rewritten `<dep>` → `<slug>-<dep>.service` for
  both `After=` and `Requires=`.
- Every network unit the container joins is added to both `After=` and
  `Requires=`, in declared order, so the container will not start before its
  networks exist. A container with neither `network` nor `networks` joins
  `<slug>-net`. `network: host` adds no network unit.
- Podman bridge networks route to one another by default: a container on one
  network reaches another network's containers **by IP**, even with no DNS
  between them. A network whose members must not reach the rest of the node
  sets `isolate: strict` (no traffic to any other network) or `isolate: true`
  (none to other `isolate: true` networks). Outbound internet is unaffected.
- `entrypoint` and `aliases` go through `PodmanArgs=`, not through a dedicated
  quadlet key, because the quadlet generator in older podman releases still
  shipped by long-term-support distributions has no such key. Every
  generator accepts `PodmanArgs=`.
- `resources` renders into `[Service]`, not into `PodmanArgs=--memory` etc.,
  because the quadlet generator runs the container inside the service's own
  cgroup: the unit-level lines bind the container (and any helper processes)
  with one cgroup, show up in `systemctl --user show`, and apply to a running
  unit on `daemon-reload` without a restart. Semantics: `MemoryHigh=` is the
  soft limit (the kernel reclaims and throttles inside the cgroup),
  `MemoryMax=` the hard one (OOM-kill inside the cgroup beyond it), and
  `MemorySwapMax=0` keeps the container out of swap entirely — so on a node
  sized so the declared limits sum below physical RAM, a burst degrades
  predictably instead of swapping the host. `memory_swap_max` presupposes
  host swap exists: the baseline establishes it
  (`bootstrap-node/references/hardening-recipes.md` § "Host swap") and
  `node.yaml:hardening.swap` records it; `/apply-use-case` advises when a
  doc relies on it on a node recorded without swap.
- **Validation** (`/apply-use-case` and `/modify-use-case` refuse a document
  that breaks one, naming the container and the key; `/audit-use-case`
  reports it as a static invariant):
  - `network` and `networks` are never both set;
  - every `networks` entry, and an explicitly set `network` other than
    `host`, names a key of `spec.networks`;
  - `network: host` excludes `ports`, `networks` and `aliases`. A non-host
    container excludes `listens`;
  - `cap_add` entries are bare capability names (`MKNOD`, not `CAP_MKNOD`),
    upper case;
  - `start_timeout` is a positive integer number of seconds;
  - a container sets exactly one of `image` and `build`. `image` carries a
    pinned tag (`:latest` is refused); `build` names a key of `spec.images`;
  - an image's `context` names a files volume (`source: files`) of this
    document, and its `file` follows the `subpath` rule;
  - a `ports` entry is `[<addr>:]<host>:<container>/<proto>` with single
    ports. A `listens` entry is `<port>/<proto>` or `<lo>-<hi>/<proto>`;
  - a mount names exactly one of `volume` (a key of this document's
    `spec.volumes`) or `from` (`<owner-slug>/<vol>`, § "Shared volumes");
  - a mount of a files volume (§ "Files volumes"), and every `from` mount,
    sets `ro: true`. The one exception is a `from` mount by a use-case the
    owner lists in that volume's `writers` (§ "Shared volumes"). Validation
    reads the owner's document — the sibling `<owner-slug>.md` in the same
    `use-cases/` directory — to decide: the volume must be declared there
    `shared: true`, and the read-write form needs this use-case's slug in its
    `writers`. An owner that cannot be read is a finding, never a pass;
  - `subpath` is relative: no leading `/`, and no `..` component;
  - a `oneshot` container sets no `restart`, and no other container lists it
    in `depends_on`. Nothing would ever start it for them;
  - `resources` is a mapping whose keys are limited to `memory_max`,
    `memory_high`, `memory_swap_max`, `cpus`, `cpu_weight`;
  - `memory_max`, `memory_high` and `memory_swap_max` are sizes
    (e.g. `512MiB`, `4GiB`, plain bytes) or `infinity` — the renderer converts
    them to plain bytes, because the rootless user manager rejects suffixed
    values (`Invalid memory limit … Invalid argument`); when both
    `memory_high` and `memory_max` are set, `memory_high` must not exceed
    `memory_max`;
  - `cpus` is a positive number of cores (minimum 0.01) and renders as
    `CPUQuota=<round(cpus*100)>%` (single `%` — see the Rules list);
    `cpu_weight` is an integer 1..10000 and renders as `CPUWeight=`; `cpus`
    and `cpu_weight` are mutually exclusive — quota caps, weight only
    shares under contention.
- `<source>` of a mount is:
  - `/var/lib/drydocc/volumes/<slug>/<vol>` for `volume: <vol>`;
  - `/var/lib/drydocc/volumes/<owner-slug>/<vol>` for `from: <owner-slug>/<vol>`;
  - either of the above followed by `/<subpath>` when the mount sets
    `subpath`, which mounts one file or subdirectory of the volume (e.g. a
    single configuration file at the path the image reads it from).
- `Volume=` has exactly three colon-separated fields — source, target, and
  one optional **options** field. `<opts>` is the comma-joined list of the
  options below, in this order; when the list is empty, omit the field *and*
  its colon. Never append an option to the target with a comma:
  `<src>:/data,ro` mounts read-write at a directory literally named
  `/data,ro`.
  - `Z` — the relabel option, or `z` for a volume more than one container
    mounts: one that two containers of this document mount (a `oneshot`
    container counts), or a shared volume, on the owner's mounts and every
    consumer's alike (§ "Shared volumes"). A private relabel by one container
    locks every other out. **The agent decides, the renderer does not.** The
    agent reads `system_facts.mac_framework` (enum documented in
    `references/node-profile.md`), checks the recorded framework against that
    framework's own probe tables — never guesses — and passes the verdict to
    every rendering tool as `relabel: true|false`: `true` only
    when the recorded framework is the kind that relabels bind-mount contexts;
    `false` when the value is `none`, `unknown`, or a framework that doesn't
    use this idiom. (An unconditional emit is often harmless — the option is
    commonly a no-op where nothing enforces relabeling — but "often harmless"
    is not the same as verified, and the fact exists precisely so this doesn't
    have to be guessed.)
  - `ro` — included when the mount declares `ro: true`.

  So a read-only mount renders `<src>:<target>:Z,ro` where relabeling
  applies and `<src>:<target>:ro` where it does not; a read-write mount
  renders `<src>:<target>:Z` or plain `<src>:<target>`.
- If `spec.env_from` is set, an `EnvironmentFile=` line is emitted. The
  apply procedure ensures the env file exists before starting the unit
  (via the `secrets` handshake).

### `<slug>-<image>.build` (one per `spec.images.*`)

```ini
[Unit]
Description=<slug>/<image> image (drydocc)

[Build]
ImageTag=localhost/drydocc/<slug>-<image>:<ctx>
File=/var/lib/drydocc/volumes/<slug>/<context>/<file or Containerfile>
SetWorkingDirectory=/var/lib/drydocc/volumes/<slug>/<context>
Pull=missing
PodmanArgs=--memory=<spec.memory>          # only if set, e.g. 2g
```

It has no `[Install]` section: a container whose `Image=` names the `.build`
file makes quadlet start the build first, so the image is built when, and only
when, a container needs it. Rules are in § "Built images" below.

### Built images

An image a use-case builds on the node, rather than pulls (`spec.images`, the
schema in `conventions` → `references/use-case-doc.md`). Use it when no
published image carries what a container needs, for example one service plus
a daemon from another image.

- **The Containerfile is the pin.** Its build context is a files volume of
  the same document, so it lives in git under
  `<slug>.files/<context>/`. Every `FROM` pins a digest (`@sha256:`), or
  names an earlier stage of the same file, or `scratch`. The same holds for
  every image a `COPY`/`ADD --from=` or a `RUN --mount=…,from=` names (a
  numeric stage index counts as a stage). `validate_use_case` refuses
  anything else. Whatever the Containerfile fetches during the build
  is pinned too: an exact package version (derived from the pinned base where
  it must match a package already in it), a release URL with its checksum,
  never an unpinned "latest". A pin that has vanished upstream must make the
  build fail, not fall back to another version.
- **The tag follows the context.** `<ctx>` is the first 12 hex digits of a
  sha256 over the context tree (sorted relative paths and file bytes),
  computed from the fork by the renderer. Changing any file in the context
  changes the `.build` unit and every container that uses it, which is how
  `/modify-use-case` and `/audit-use-case` see the change. An unchanged
  context renders identically, and podman's layer cache makes a rebuild at
  boot cheap.
- **Building needs what the Containerfile fetches.** The build runs as
  `doccap` under rootless podman, with network access unless the
  Containerfile needs none. A `FROM` image that is already present (the
  same digest another container of the node runs) is not pulled again
  (`Pull=missing`).
- **Cap the build's memory** with the image's `memory` (`2g`, `512m`). A
  package manager that misbehaves on a flaky mirror can otherwise exhaust
  the node during a build, which runs outside any container limit of the
  use-case.
- **Currency is the base's.** A built image is current exactly when its
  `FROM` digests are. A digest never moves, so updating the base is a
  `/modify-use-case` that edits the `FROM` line.

### `<slug>-<network>.network` (one per `spec.networks.*`)

```ini
[Unit]
Description=<slug>/<network> (drydocc)

[Network]
NetworkName=<slug>-<network>
Internal=true                              # only if spec.internal == true
Subnet=<spec.subnet>                       # only if set, a CIDR
Options=isolate=<true|strict>              # only if spec.isolate is true or strict

[Install]
WantedBy=default.target
```

### Volumes

**`.volume` units are NOT emitted.**
Persistent storage is always bind-mounted from
`/var/lib/drydocc/volumes/<slug>/<vol>/`. The apply procedure creates
this host directory directly with the declared mode/owner via
`sudo install -d -o <owner> -g <group> -m <mode>`. The `volumes:`
frontmatter list and `spec.volumes.*` map exist solely to drive that
step. A `from:` mount is not a volume of the consuming use-case and is never
listed in its `volumes:`.

`owner` is a host `user:group` (default `doccap:doccap`), or
`container:<uid>:<gid>`: the ids **as a container sees them**, for a volume
whose root a container's non-root user must own (an application served as
`www-data`, a database running as its own user). Rootless podman maps those
ids into doccap's subordinate range, so they have no stable host name. Create
such a volume as doccap, then hand it over inside doccap's user namespace:

```bash
sudo install -d -o doccap -g doccap -m <mode> /var/lib/drydocc/volumes/<slug>/<vol>
podman unshare chown <uid>:<gid> /var/lib/drydocc/volumes/<slug>/<vol>
```

Verify, and audit, the same way: `podman unshare stat -c '%u:%g %a' <dir>`
must read `<uid>:<gid> <mode>`. A host-side `stat` shows mapped numbers, which
are not drift.

#### Files volumes

A volume with `source: files` holds configuration the admin writes, not data
the service writes. Its content is exactly the tree at
`nodes/<node>/use-cases/<slug>.files/<vol>/` in the fork, copied verbatim. It
is a mirror: a file deleted from git is deleted from the node. The defaults
are `mode: "0755"` (directories) and `file_mode: "0644"` (files), so a
container's non-root user can read its configuration. Both can be overridden
on the volume.

- **No secrets and no templating.** A files tree is published to every clone
  of the fork, exactly like the document. A secret value goes through
  `env_from`, a per-node value through `env`. If a service can only read a
  secret from a file, it is out of scope — raise it with the admin as a
  framework change.
- **Always mounted read-only.** A write inside the container would be undone
  by the next sync, and the audit would report it as drift.

**Goal.** The volume directory on the node holds exactly the tree in git,
owned by the volume's owner, with the declared directory and file modes.

```bash
SRC=nodes/<self>/use-cases/<slug>.files/<vol>   # in the fork's working copy
DST=/var/lib/drydocc/volumes/<slug>/<vol>
sudo install -d -o <owner> -g <group> -m <mode> "$DST"
sudo rsync -rlpt --delete --chown=<owner>:<group> \
  --chmod=D<mode>,F<file_mode> "$SRC/" "$DST/"
```

`-p` is not optional: without it `rsync` ignores `--chmod`, and the files
land with the source's mode masked by the umask, possibly unreadable to the
container's user.

On the `on_client` surface the tree is on the laptop, not the node. Send it
with the same `rsync` over the node connection, with `--rsync-path="sudo
rsync"`, through `node-exec`'s SSH options.

**Verification.** The sha256 of every file under `$DST` (relative paths,
sorted) equals the same list computed over `$SRC`, and no other file exists
under `$DST`. Journal the file count and the combined digest, never the
content.

Who runs it:
- `/apply-use-case` syncs at bring-up, for every apply mode. A rebuild
  repopulates the volume from git, so it is never counted as data lost.
- `/modify-use-case` re-syncs when the tree changed, then restarts every
  container that mounts the volume. A single-file `subpath` mount keeps the
  file it was started with until a restart, so restarting is not optional.

#### Shared volumes

A volume with `shared: true` may be mounted read-only by other use-cases on
the same node. Typical use: certificates one use-case obtains and others
serve. The owner declares and writes it, and a consumer mounts it as
`{ from: <owner-slug>/<vol>, target: <path>, ro: true }`.

The owner may also name use-cases that **write** to it, with
`writers: [<consumer-slug>, …]` next to `shared: true`. Typical use: a
provisioning service that edits the account files of the service owning the
volume. A listed writer mounts it without `ro`. Rules:

- the consumer lists the owner in its top-level `depends_on`, and the owner
  must be `active` before the consumer is applied;
- consumers only read, unless the owner lists them in `writers`. A `writers`
  entry is a slug, never a wildcard. A writer edits only the files the
  owner's `## Runbook` names as its contract, keeps the owner's file modes and
  ownership, and coordinates with the owner's own writers (the owner's lock
  convention, atomic replaces). The owner's audit manifest lists those files
  as config surfaces whose note names the writer, because they change by
  design;
- on a node whose `system_facts.mac_framework` relabels bind mounts, a
  shared volume uses the shared relabel option (`z`) on every mount of it,
  the owner's included. A private relabel (`Z`) by either side would lock
  the other out;
- the owner backs it up, and a consumer never does. `/remove-use-case`
  refuses to retire the owner while a non-retired consumer still mounts it;
- a consumer reads files with its own user. When the owner writes files only
  its own user may read (a private key, say), granting the consumer access is
  the owner's job (a group or mode its writer sets). Document it in both
  use-cases' `## Runbook`.

## Jobs

A use-case's scheduled work: renewing a certificate, running an application's
background worker, reacting to a change in a volume it reads. Declared under
`spec.jobs`, rendered on the node like the backup automation, never committed:

```yaml
spec:
  jobs:
    renew:
      schedule: "*-*-* 03,15:17:00"     # HH:MM, or a literal OnCalendar= expression
      run: certbot                      # a oneshot container of this use-case
      watch: { volume: certs, path: live }
      then:
        - exec: { container: proxy, command: "nginx -s reload" }
      timeout: 900                      # seconds; default 900
    cron:
      schedule: "*:0/5"
      exec: { container: app, user: www-data, command: "php -f /var/www/html/cron.php" }
```

- **`run`** starts a `oneshot` container of this use-case and waits for it to
  exit. **`exec`** runs `command` (shell words) in a running container of this
  use-case, optionally as `user`. A job has at most one of the two.
- **`watch`** names a tree: `volume: <vol>` of this use-case, or `from:
  <owner-slug>/<vol>` of a shared volume this use-case mounts. `path` is
  relative and defaults to the whole volume. Each run computes one digest of
  the tree, following symbolic links, and compares it with the previous run's.
  The first run only records it.
- **`then`** is a list of `restart: <container>` and `exec: {container,
  command, user}` actions on **this use-case's** containers, run in order
  after a successful `run`/`exec`. With `watch`, they run only when the
  digest changed. Without `watch`, they run after every success. A use-case
  that must react to another's change declares its own job watching the
  shared volume. The owner never acts on a consumer's containers.
- **Validation** (refused like any other spec error): `schedule` is set; at
  least one of `run`, `exec`, `then`; `run` names a `oneshot` container;
  `exec` and `then` name non-`oneshot` containers of this use-case; a `watch`
  `from:` is a shared volume this use-case mounts; `path` follows the
  `subpath` rule.

**Rendered files**, per job, with `<job>` = `job-<slug>-<name>`:

- **Script** `~/.config/drydocc/<job>.sh`, mode `0700`, assembled from the
  declaration. Sections absent from the declaration are left out:

  ```bash
  #!/usr/bin/env bash
  # Rendered by drydocc from spec.jobs.<name> of use-case <slug>. Do not edit; re-render.
  # drydocc-contract: 2
  set -uo pipefail
  JOB=<job>; ST=/var/lib/drydocc/jobs/<slug>-<name>
  if [ -r "$HOME/.config/drydocc/notify.sh" ]; then
    . "$HOME/.config/drydocc/notify.sh"
  else
    dd_notify() { :; }; dd_hb_arm() { :; }; dd_hb_disarm() { :; }; dd_check_overdue() { :; }
  fi
  exec 9>"$ST.lock"
  flock -n 9 || { echo "$JOB already running"; exit 0; }
  rc=0; changed=no; n=0; CAP="$ST.capture"; : > "$CAP"

  # run — or exec (output captured for the evidence tail)
  systemctl --user start <slug>-<run>.service >>"$CAP" 2>&1 || rc=$?
  podman exec [--user <user>] <slug>-<container> <command> >>"$CAP" 2>&1 || rc=$?

  # watch — the digest is taken inside doccap's user namespace, so files a
  # container user owns are readable
  if [ "$rc" -eq 0 ]; then
    W=/var/lib/drydocc/volumes/<slug or owner-slug>/<vol>/<path>
    now=$(podman unshare sh -c 'cd "$1" && find -L . -type f -print0 | sort -z | xargs -0r sha256sum | sha256sum' sh "$W" | cut -d' ' -f1) || rc=$?
    prev=$(cat "$ST.watch" 2>/dev/null || true)
    [ "$rc" -eq 0 ] && [ -n "$prev" ] && [ "$now" != "$prev" ] && changed=yes
    [ "$rc" -eq 0 ] && printf '%s\n' "$now" > "$ST.watch"
  fi

  # then — after success; with watch, only on a change
  if [ "$rc" -eq 0 ] && [ "$changed" = yes ]; then     # without watch: if [ "$rc" -eq 0 ]; then
    systemctl --user restart <slug>-<container>.service >>"$CAP" 2>&1 || rc=$?
    podman exec [--user <user>] <slug>-<container> <command> >>"$CAP" 2>&1 || rc=$?
  fi

  printf '%s rc=%s changed=%s\n' "$(date -u +%FT%TZ)" "$rc" "$changed" >> "$ST.log"
  if [ "$rc" -eq 0 ]; then
    printf '0\n' > "$ST.fail"; dd_hb_arm "$JOB" <interval-seconds>
  else
    n=$(( $(cat "$ST.fail" 2>/dev/null || echo 0) + 1 )); printf '%s\n' "$n" > "$ST.fail"
    mkdir -p /var/lib/drydocc/evidence
    EV="/var/lib/drydocc/evidence/$(date -u +%Y%m%dT%H%M%SZ)-$JOB.log"
    tail -n 40 "$CAP" > "$EV"
    dd_notify run-failed "$JOB on <node> failed" "rc=$rc failures=$n evidence=$EV"
    if [ "$n" -ge 3 ] && [ $(( (n - 3) % 7 )) -eq 0 ]; then
      dd_notify admin-attention "$JOB on <node> keeps failing" "failures=$n evidence=$EV"
    fi
  fi
  exit "$rc"
  ```

  `<interval-seconds>` is computed at render time from `schedule`, exactly as
  `node-notify/references/notify-recipes.md` § "Arming a missed-run alarm"
  defines it. A job whose interval is too long to arm is watched by the
  maintenance sweep (§ "Jobs too long to arm" there), with `$ST.log` as its
  run log.

  A failure alert is **self-contained**: the body carries the rc, the
  consecutive-failure count and the path of the evidence file holding the
  failing step's last 40 output lines — never a "see the journal" reference,
  which on a small node may already be rotated away. The counter, the
  escalation hop and the content rules are
  `node-notify/references/notify-recipes.md` § "Repeat damping and
  escalation" and § "Message content"; the evidence file is node-local only
  (it may hold volume paths and addresses the message must never carry) and
  is rotated by the sweep's `logs-bounded` item. The
  `# drydocc-contract:` marker makes a script stale when this template
  changes even if the declaration never did — the next apply or modify
  re-renders it, and the audit's job-file comparison sees the difference
  until then.

  A job that transfers data between nodes authenticates with **declared
  credentials** — a key, a token — never by the peer's network location. A
  source-address pin is an undeclared authorization input: it breaks
  silently when the peer rejoins the network with a new address, and the
  failure then reads as a generic transfer error. See
  `conventions/references/backup-targets.md` § "rsync credentials" for the
  same rule on backup targets.
- **Service** `~/.config/systemd/user/drydocc-<job>.service`: `Type=oneshot`,
  `ExecStart=` the script, `TimeoutStartSec=` the job's `timeout`.
- **Timer** `~/.config/systemd/user/drydocc-<job>.timer`: `OnCalendar=` from
  `schedule` (`HH:MM` → `*-*-* HH:MM:00`), `Persistent=true`.

**Bring-up and teardown.** `/var/lib/drydocc/jobs/` and the shared evidence
store `/var/lib/drydocc/evidence/` are brought up before every render or
refresh (`sudo install -d -o doccap -g doccap -m 0750 /var/lib/drydocc/jobs
/var/lib/drydocc/evidence`). `/var/lib/drydocc` is root-owned on a fresh node,
so the job script's own `mkdir -p` of the evidence store would fail; the
bring-up is idempotent, a no-op when present. These are plain units, so they
are enabled normally:

```bash
systemctl --user daemon-reload
systemctl --user enable --now drydocc-<job>.timer
# teardown
systemctl --user disable --now drydocc-<job>.timer drydocc-<job>.service
rm -f ~/.config/systemd/user/drydocc-<job>.{service,timer} ~/.config/drydocc/<job>.sh
systemctl --user daemon-reload
```

On teardown, disarm the job's missed-run alarm (`dd_hb_disarm <job>`) and
delete `$ST.watch`, `$ST.fail` and `$ST.capture`. The run log stays as
history.

**Verification.** `systemctl --user list-timers drydocc-<job>.timer` shows a
next elapse. Then `systemctl --user start drydocc-<job>.service` once by hand
(apply and modify do this, so a broken job fails while the admin is watching,
not at 3 a.m.), and its run log's last line reads `rc=0`.

## The drydocc tools

The scriptable core of the use-case workflows ships at `scripts/drydocc/`
as eleven operations, reached two ways with the same names and arguments:

- **As MCP tools**, from `scripts/drydocc/mcp_server.py` (stdio). It needs
  python3 with the `mcp` and PyYAML packages. Register it from a fork
  checkout:

  ```json
  {
    "mcpServers": {
      "drydocc": {
        "command": "python3",
        "args": ["scripts/drydocc/mcp_server.py"],
        "cwd": "<fork root>"
      }
    }
  }
  ```

- **From a shell**, as `python3 scripts/drydocc/drydo.py <operation> …`
  (`render-quadlets --node <self> --slug <slug> --relabel`). It needs
  python3 with PyYAML only. This is the fallback when the server is not
  configured.

| operation | used by |
|---|---|
| `render_quadlets` | `/apply-use-case` (this skill's render) |
| `diff_quadlets` | `/modify-use-case` (render + compare with the node's quadlets) |
| `write_quadlets` | `/apply-use-case`, `/modify-use-case` (write the changed and added files) |
| `audit_probe_run` | `/audit-use-case` Tier 1 (probe + quadlet comparison) |
| `validate_use_case` | the static invariants (every finding, not the first) |
| `list_use_cases` | `/list-use-cases` |
| `resume_pointer_status` | `/continue-last-command` |
| `owes_restore` | the journal's "Rebuilt, not yet restored" query |
| `lingering_launch`, `lingering_poll`, `lingering_cleanup` | `node-exec`'s `NODE_RUN_LINGER` |

Every operation takes the bound node's name (and a slug), never a path, and
refuses anything outside `nodes/<node>/`. A node-touching one also takes the
bound surface. `render_quadlets` and `diff_quadlets` return a `digest` of
the render; `write_quadlets` requires the digest of the render the admin
confirmed and refuses if the render changed since, so what lands on the node
is what was approved. It also refuses a file another use-case on the node
declares (§ "Naming"). Every comparison ignores trailing newlines: a file
written with an extra final newline is not a change. A failure comes back
as an error carrying its message. An
operation that renders or probes returns a `replay` line: the `drydo.py`
command that repeats it. That line is what a journal's `## Commands`
records, so an admin can re-run the step at that entry's commit without
the agent. No operation prints, logs, or returns a secret value.

When neither python3 nor PyYAML is available where the agent runs, each
skill's written procedure remains the contract to follow by hand.

## What this skill does NOT do

- Migrate from docker-compose (out of scope).
- Manage non-container services (system packages, firewall rules). A job
  only ever runs containers of its own use-case.
- Detect drift. The render function above is the building block;
  `/audit-use-case` owns the comparison.
