# Use-Case Document Convention

## Path

Use-case documents live at `nodes/<node>/use-cases/<slug>.md`, where `<slug>` is a kebab-case identifier (e.g., `nextcloud`, `monitoring-stack`). Two non-retired slugs on a node must not be prefix-related — one equals the other plus `-…` (`app` vs `app-worker`): their on-node `<slug>-<name>` artifacts could not be told apart. `podman-quadlets` § "Naming" states the ownership rule; `/create-use-case` refuses a conflicting slug, and `validate_use_case` reports an existing pair.

## Sibling-File Convention

To avoid a filesystem collision between a file named `<slug>.md` and a directory of the same name, all artifacts belonging to a use-case live as siblings with a dot-separated kind suffix:

- **`<slug>.md`** — this document
- **`<slug>.secrets.yaml`** — secrets manifest (required only if `has_secrets: true` in frontmatter; see `secrets.md`)
- **`<slug>.audit.yaml`** — audit manifest (entirely optional; see `audit-manifest.md`)
- **`<slug>.backup.yaml`** — backup manifest (entirely optional; see `backup-manifest.md`)
- **`<slug>.files/<vol>/`** — a directory, present only for a volume that declares `source: files`: the configuration files that volume holds on the node, verbatim. No secret values and no templates. The sync rules are in `skills/podman-quadlets/SKILL.md` under `#### Files volumes`. Such a directory is also where a locally built image's Containerfile and build context live (`spec.images`, below).

Quadlet files are rendered on apply from the doc's `spec:` block and live only on the node at `~/.config/containers/systemd/<slug>-<name>.{container,network,build}` — one per declared container, network and image. No `<slug>.quadlets/` directory exists in git.

This convention keeps all artifacts of a use-case greppable by slug and avoids the dir-vs-file name collision.

## Frontmatter Schema

Every use-case document opens with a YAML frontmatter block. This block is the machine-readable contract; all fields must be present. Here is the schema:

```yaml
---
name: nextcloud
status: active
owner: doccap
summary: Nextcloud + Postgres + eturnal TURN server
created: 2026-05-18
last_applied: 2026-05-18T14:22:00Z
last_applied_commit: a501e0b
depends_on: []
containers: [nextcloud-app, nextcloud-db, eturnal]
networks: [nextcloud-net]
volumes: [nextcloud-data, nextcloud-db-data]
ports: ["443/tcp", "3478/udp"]
has_secrets: true
spec:
  networks:
    nextcloud-net:
      internal: false                       # optional; default false
  volumes:
    nextcloud-data:
      mode: "0750"                          # optional; default 0750
      owner: "doccap:doccap"              # optional; default doccap:doccap
    nextcloud-db-data: {}
  containers:
    nextcloud-app:
      image: docker.io/nextcloud:29.0.4-apache   # PINNED TAG REQUIRED — :latest is a validation error
      network: nextcloud-net                # default <slug>-net
      env:
        NEXTCLOUD_LOGLEVEL: "info"
      env_from: /etc/drydocc/secrets/nextcloud.env  # required iff has_secrets: true
      mounts:
        - { volume: nextcloud-data, target: /var/www/html, ro: false }
      ports:
        - "443:443/tcp"                     # <host>:<container>/<proto>
      depends_on: [nextcloud-db]            # sibling container names → systemd After=/Requires=
      restart: on-failure                   # default on-failure
      exec: ""                              # optional; overrides CMD
---
```

### Field Descriptions

- **`name`** — Must equal the filename stem (e.g., `nextcloud`). Kebab-case, alphanumeric + hyphens only.
- **`status`** — Enum: `planned | active | retired`. Governs `/list-use-cases` filtering and which use-cases `/audit-use-case` selects when invoked without a slug (only `active` ones). `status` is itself audited for coherence (drift conditions defined in `audit-use-case/references/audit-recipes.md` § "Comparison table", Status coherence row). The lifecycle is one-directional and each transition has exactly one owner: a document is born `planned` (by `/create-use-case`'s authoring half or by `/onboard-node`'s scaffolding) and committed in that state; `/apply-use-case` is the **only** transition to `active`, and it sets `last_applied` in the same commit; `/remove-use-case` is the only transition to `retired`. A `planned` document with a null `last_applied` is therefore always safe to re-apply. `retired` means the use-case has been decommissioned; the document is preserved under `_retired/` as its final declared state; its history is the node journal's `scope: use-case/<slug>` entries. **Rebuild mode is a self-transition, not a new one**: `/apply-use-case` can re-apply an `active` document whose runtime footprint is entirely gone from the node, refreshing `last_applied`/`last_applied_commit` without changing `status`. The "always safe to re-apply" guarantee is not weakened by this — rebuild replaces the bookkeeping test with live evidence of total absence, confirmed by the admin before it proceeds.
- **`owner`** — Typically `doccap` (the agent account). May differ if a human or external system owns the service.
- **`summary`** — One-line human summary of what the use-case provides (e.g., "Nextcloud + Postgres + eturnal TURN server").
- **`created`** — ISO date (YYYY-MM-DD) when this use-case was first declared.
- **`last_applied`** — ISO datetime (YYYY-MM-DDTHH:MM:SSZ, UTC) when `/apply-use-case` or `/modify-use-case` last touched the live system. `null` if the use-case has never been applied.
- **`last_applied_commit`** — Short commit SHA (7–12 chars) matching the commit that journaled the most recent `/apply-use-case` or `/modify-use-case`. Allows diffing the state at that timestamp. `null` if never applied. **Not bumped by `/audit-use-case`** — this field means "last touched the live system", which an audit by construction never does; audit records its own timestamps in `<slug>.audit.yaml`.
- **`depends_on`** — List of other use-case slugs (strings) that must exist and be active on the same node before this one is safe to bring up (e.g., `["base-network", "storage"]`). Empty list if none.
- **`containers`** — List of container names (as they appear in quadlets and `podman ps`). May be empty if the use-case does not declare containers.
- **`networks`** — List of custom podman network names declared by this use-case. May be empty.
- **`volumes`** — List of named volumes declared by this use-case. May be empty.
- **`images`** — List of the images this use-case builds on the node (`spec.images` keys). Present only when `spec.images` is; a document that builds nothing omits it.
- **`ports`** — The use-case's **firewall list**: every port that must be reachable from outside the node, and nothing else. Strings in the format `"<port>/<proto>"` or, for a range, `"<lo>-<hi>/<proto>"` (always quoted, so they parse as strings, not numbers). Examples: `["443/tcp", "3478/udp", "49152-65535/udp"]`. May be empty. Each entry becomes one tagged rule in the node's firewall (per `system_facts.firewall.tool`). The list is not the same as the containers' published ports. A port published only on a loopback address (`"127.0.0.1:8080:80/tcp"` under a container's `ports`) is never listed here. A host-network container publishes nothing, but may still need an entry here for what it `listens:` on. A range is opened as a whole and is never expected to be listening as a whole.
- **`has_secrets`** — Boolean. If `true`, a sibling `<slug>.secrets.yaml` file must exist and contain the secrets manifest (see `secrets.md`). When `true`, every container in `spec.containers` that needs the values must set `env_from` to the manifest's `target_path` (typically `/etc/drydocc/secrets/<slug>.env`).
- **`spec`** — The implementation block consumed by the render function in `podman-quadlets` to produce on-node quadlets. It has three sub-keys, `networks`, `volumes` and `containers`, plus the optional `jobs`. Invariant: the names under `spec.networks`/`spec.volumes`/`spec.containers` (and `spec.images`, when present) MUST equal the top-level `networks`/`volumes`/`containers` (and `images`) lists (the lists are the public summary `/list-use-cases` parses; `spec:` is the implementation detail). The full per-key schema lives in `skills/podman-quadlets/SKILL.md` under `## Render from spec`. Beyond the keys in the example above, a container may set `networks`, `network: host` with `listens`, `aliases`, `cap_add`, `hostname`, `user`, `entrypoint`, `healthcheck`, `start_timeout` and `resources` (per-container CPU/memory limits), and a network may set `subnet` and `isolate` (`true` or `strict`). A volume may set `source: files` (with `file_mode`) or `shared: true` (optionally with `writers`, the use-cases allowed to mount it read-write), and a mount may set `subpath`, or name `from: <owner-slug>/<vol>` in place of `volume`. A container may set `oneshot: true`, and `spec` may hold a fourth sub-key, `jobs`, for the use-case's scheduled work (`skills/podman-quadlets/SKILL.md` under `## Jobs`). `jobs` names no containers, networks or volumes of its own, so it has no top-level summary list. `spec` may also hold `images`: an image built on the node from a Containerfile in one of this document's files volumes, `{ context: <files volume>, file: <path, default Containerfile>, memory: <optional build cap> }`. A container then sets `build: <image>` in place of `image:`. Every `FROM` of that Containerfile pins a digest, which replaces the pinned-tag rule for that container (`skills/podman-quadlets/SKILL.md` under `### Built images`). Each key's render line and validation rule is defined there, not here.

## Body Sections

After the frontmatter, the document continues with four required markdown sections in this order, plus one optional fifth (`Migration`) placed between `Runbook` and `Quadlets`:

### Intent

A narrative section (2–4 paragraphs) explaining:
- What this use-case serves (e.g., "Web CMS for team documentation").
- Why it exists (business or operational rationale).
- Who uses it and how.
- Any key dependencies or assumptions.

### Architecture

A technical section describing:
- All containers declared in frontmatter, their roles, and dependencies.
- Networks: custom networks, bridge/host modes, overlay topology if multi-node.
- Volumes: mount points, data lifecycle, backup strategy if relevant.
- How containers communicate (inter-container networking, port mappings).
- Any external dependencies (databases, caches, external APIs).

Include a diagram if helpful (e.g., ASCII or link to external).

### Runbook

Operational guidance:
- **Bring-up**: manual steps or agent command (`/apply-use-case`, the sole owner of the `planned → active` transition) to provision and start services.
- **Common operations**: scaling, backup/restore, config hot-reload.
- **Known issues**: workarounds, gotchas, performance tuning.
- **Debugging**: how to inspect logs, check container health, manually test endpoints.

Agent appends learnings here as `/audit-use-case` or human troubleshooting uncover issues. This is `/audit-use-case`'s `[n] note` capture-back choice: a dated bullet recording a finding the admin chose not to promote into `spec:`.

### Migration (optional)

Present on a document that adopts something already running on the node:

- a host-native service, either a mapped daemon being replaced by a container
  image or a capture-only document for a service with no container
  equivalent yet;
- containers that need more than the defaults to be found: run by another
  user, or under names other than their spec keys.

Absent on every other use-case.

This section is **parsed**, so its head is a fixed set of labelled lines,
followed by free prose. Every line is optional, and a container-only adoption
may carry nothing but `owner:` and `containers:`:

```
owner:       legacy
containers:  app=systemd-wiki, db=systemd-wiki-db
units:       nginx.service, certbot.timer, legacy/app-cleanup.timer
packages:    nginx, nginx-common
config:      /etc/nginx
data:        /var/www/html
ports:       80/tcp, 443/tcp
enabled:     true
```

These fields are machine-consumed during an adoption cut-over, and each has
exactly one job:

- **`owner:`** is the user whose rootless podman runs the legacy containers.
  Absent means `doccap`, and `root` means the node's rootful podman. It is the
  only field that says where `/apply-use-case` looks for them.
- **`containers:`** holds `<spec-key>=<legacy-name>` pairs, comma-separated:
  the name each declared container's predecessor carries on the box today. A
  spec key that is not listed adopts a legacy container of its own name.
- **`units:`** names the host units the use-case replaces, comma-separated: a
  system unit bare (`nginx.service`), and one of a user's own units as
  `<user>/<unit>` (`legacy/app-cleanup.timer`). It is the only
  field that identifies what `/apply-use-case` disables. The older
  single-unit form `unit: <unit>` is read as a one-item `units:`. A document
  never carries both.
- **`config:`** and **`data:`** are comma-separated host paths. They are the
  only source of truth for what that command copies into the declared
  volumes from a host unit. A legacy container's sources are read from the
  container itself. Nothing else in the document carries a legacy path:
  `spec.volumes.<vol>` holds mode and owner, and `spec.containers.*.mounts[]`
  holds the in-container target. How the paths are joined to volumes is
  `/apply-use-case`'s procedure, not this schema's.

`packages:`, `ports:`, and `enabled:` carry what the onboarding probe found and are read by humans only, so a capture-only document is a worklist item someone can act on rather than a dead end. A capture-only document additionally has empty `containers`/`networks`/`volumes` lists with matching empty `spec:` sub-keys; `/apply-use-case` refuses it until the section is worked up into a real `spec:` block.

### Quadlets

A one-line pointer: *"Generated on apply from frontmatter `spec:`. See on-node `~/.config/containers/systemd/<slug>-*.{container,network}`."* No in-repo quadlet files exist; the render mapping is documented in `skills/podman-quadlets/SKILL.md`.

## Retirement

When a use-case reaches end-of-life:
1. `/remove-use-case <slug>` sets `status: retired` in the frontmatter.
2. It moves the entire use-case (all `<slug>.*` siblings) to `nodes/<node>/use-cases/_retired/<slug>/`.
3. The document stays under `_retired/<slug>/` as the use-case's final declared state. Its history — the create, every apply and modify, and the retirement itself — is the node journal's `scope: use-case/<slug>` entries; there is no second record. The retired entry no longer appears in `/list-use-cases` output (status filter).

## Example

See `../assets/example-vps/use-cases/nextcloud.md` for a fully-fleshed example conforming to this convention.
