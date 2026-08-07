# DevOS Box2

Version: 0.1.0

Status: Foundation Prototype

## PostgreSQL Access Hardening (BOX-02-03B)

All local (Unix socket) and loopback TCP connections to PostgreSQL now require
SCRAM-SHA-256 password authentication. Passwordless access such as
`docker exec devos-postgres psql -U devos -d devos -c "SELECT 1;"` is blocked.

- Policy file: `database/postgres/pg_hba.conf`
- Mounted read-only into the container at
  `/var/lib/postgresql/data/pg_hba.conf` (cannot be modified from inside the
  container).
- The `local` rule is the primary hardening target and is complete on its own.
- Host connections via the published port (5433:5432) originate from the Docker
  bridge gateway inside the container; if host -> container TCP access is
  required, an additional `host` rule for the actual bridge gateway must be
  added after verifying the real network configuration (see the note in
  `database/postgres/pg_hba.conf`).

> NOTE: The read-only mount assumes the `postgres_data` volume is already
> initialized. On a fresh (empty) volume the image entrypoint writes
> `pg_hba.conf` during first-time initialization and would fail against a
> read-only mount. Initialize the volume once before enabling the read-only
> mount, or apply the policy file after first init.
