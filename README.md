# DevOS Box2

Version: 0.1.0

Status: Foundation Prototype

## PostgreSQL Access Hardening (BOX-02-03B)

All local (Unix socket) and loopback TCP connections to PostgreSQL now require
SCRAM-SHA-256 password authentication. Passwordless access such as
`docker exec devos-postgres psql -U devos -d devos -c "SELECT 1;"` is blocked.

- Policy file: `database/postgres/pg_hba.conf`
- Mounted read-only into the container at `/etc/postgresql/pg_hba.conf` (outside
  the data dir, so the image entrypoint's `chown` on `/var/lib/postgresql/data`
  is not blocked) and pointed to via `hba_file=/etc/postgresql/pg_hba.conf`.
  The file cannot be modified from inside the container.
- The `local` rule is the primary hardening target and is complete on its own.
- Host connections via the published port (5433:5432) originate from the Docker
  bridge gateway inside the container; if host -> container TCP access is
  required, an additional `host` rule for the actual bridge gateway must be
  added after verifying the real network configuration (see the note in
  `database/postgres/pg_hba.conf`).
