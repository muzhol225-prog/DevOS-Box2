// BOX-02-03B: PostgreSQL Access Hardening tests.
//
// These tests verify that passwordless PostgreSQL access is blocked and that
// restricted roles carry no elevated privileges. They require a running
// `devos-postgres` container; when Docker/PostgreSQL is unavailable they SKIP
// gracefully (they never create roles or modify data).
//
// The tests authenticate WITH the password (read from the environment) to run
// privilege checks. The password is never hardcoded and never written to any
// tracked file.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const CONTAINER = 'devos-postgres';
const PG_USER = process.env.POSTGRES_USER ?? 'devos';
const PG_DB = process.env.POSTGRES_DB ?? 'devos';
const PG_PASSWORD = process.env.POSTGRES_PASSWORD ?? '';

function containerRunning(): boolean {
  try {
    const out = execFileSync(
      'docker',
      ['ps', '--filter', `name=${CONTAINER}`, '--format', '{{.Names}}'],
      { encoding: 'utf8', stdio: 'pipe' },
    );
    return out.trim() === CONTAINER;
  } catch {
    return false;
  }
}

// Runs a query as the superuser using the password from the environment.
function psqlQuery(sql: string): string {
  return execFileSync(
    'docker',
    [
      'exec',
      '-e',
      `PGPASSWORD=${PG_PASSWORD}`,
      CONTAINER,
      'psql',
      '-U',
      PG_USER,
      '-d',
      PG_DB,
      '-t',
      '-A',
      '-c',
      sql,
    ],
    { encoding: 'utf8', stdio: 'pipe' },
  ).trim();
}

const DB_AVAILABLE = containerRunning();

// ---------------------------------------------------------------------------
// A. Passwordless access must be blocked.
// ---------------------------------------------------------------------------
test('A: passwordless `docker exec psql -U devos -c "SELECT 1;"` must fail', { skip: !DB_AVAILABLE }, () => {
  assert.throws(
    () => {
      execFileSync(
        'docker',
        ['exec', CONTAINER, 'psql', '-U', PG_USER, '-d', PG_DB, '-c', 'SELECT 1;'],
        { encoding: 'utf8', stdio: 'pipe' },
      );
    },
    /no password supplied|password authentication failed|fe_sendauth|Peer authentication failed/,
    'passwordless SELECT succeeded — hardening is NOT applied',
  );
});

// ---------------------------------------------------------------------------
// B. migration_runner must not be a superuser.
// ---------------------------------------------------------------------------
test('B: migration_runner rolsuper = false', { skip: !DB_AVAILABLE }, (t) => {
  const exists = psqlQuery(
    `SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='migration_runner')`,
  );
  if (exists === 'f') {
    t.skip('migration_runner does not exist yet — expects Owner bootstrap');
    return;
  }
  const rolsuper = psqlQuery(
    `SELECT rolsuper FROM pg_roles WHERE rolname='migration_runner'`,
  );
  assert.strictEqual(rolsuper, 'f', 'migration_runner must not be a superuser');
});

// ---------------------------------------------------------------------------
// C. migration_runner must not be able to create roles.
// ---------------------------------------------------------------------------
test('C: migration_runner rolcreaterole = false', { skip: !DB_AVAILABLE }, (t) => {
  const exists = psqlQuery(
    `SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='migration_runner')`,
  );
  if (exists === 'f') {
    t.skip('migration_runner does not exist yet — expects Owner bootstrap');
    return;
  }
  const rolcreaterole = psqlQuery(
    `SELECT rolcreaterole FROM pg_roles WHERE rolname='migration_runner'`,
  );
  assert.strictEqual(
    rolcreaterole,
    'f',
    'migration_runner must not be able to create roles',
  );
});

// ---------------------------------------------------------------------------
// D. policy_engine_writer must have no INSERT on owner_decisions (future).
//    SKIP when owner_decisions does not exist yet.
// ---------------------------------------------------------------------------
test('D: policy_engine_writer has no INSERT on owner_decisions', { skip: !DB_AVAILABLE }, (t) => {
  const tableExists = psqlQuery(
    `SELECT EXISTS(SELECT 1 FROM information_schema.tables
       WHERE table_schema='public' AND table_name='owner_decisions')`,
  );
  if (tableExists === 'f') {
    t.skip('owner_decisions does not exist yet — SKIP (not FAIL)');
    return;
  }
  const hasInsert = psqlQuery(
    `SELECT has_table_privilege('policy_engine_writer', 'owner_decisions', 'INSERT')`,
  );
  assert.strictEqual(
    hasInsert,
    'f',
    'policy_engine_writer must not have INSERT on owner_decisions',
  );
});

// ---------------------------------------------------------------------------
// E. Real negative privilege check on an existing restricted role.
//    policy_engine_writer has SELECT + INSERT on tasks but NOT UPDATE/DELETE
//    (the only write path for state changes is the SECURITY DEFINER functions).
//    This is a real negative check that does not modify any data.
// ---------------------------------------------------------------------------
test('E: policy_engine_writer has no UPDATE/DELETE on tasks', { skip: !DB_AVAILABLE }, () => {
  const hasUpdate = psqlQuery(
    `SELECT has_table_privilege('policy_engine_writer', 'tasks', 'UPDATE')`,
  );
  const hasDelete = psqlQuery(
    `SELECT has_table_privilege('policy_engine_writer', 'tasks', 'DELETE')`,
  );
  assert.strictEqual(
    hasUpdate,
    'f',
    'policy_engine_writer must not have UPDATE on tasks',
  );
  assert.strictEqual(
    hasDelete,
    'f',
    'policy_engine_writer must not have DELETE on tasks',
  );
});
