// BOX-02-04 v2: Owner Decision Manager — integration tests.
//
// These tests verify the full Owner Decision flow against a real PostgreSQL
// instance (the `devos_test` temporary database, which has migrations 001-005
// applied). They require a running `devos-postgres` container; when Docker /
// PostgreSQL is unavailable they SKIP gracefully.
//
// The tests simulate both the AI role (policy_engine_writer) and the Owner
// role (owner_decision_manager) using SET ROLE. They create and clean up their
// own test data (a task in ARCHITECTURE_REVIEW state).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const CONTAINER = 'devos-postgres';
const PG_USER = process.env.POSTGRES_USER ?? 'devos';
const PG_DB = 'devos_test'; // temporary test database (migrations 001-005 applied)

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

// Runs a query as the superuser (devos) using the temporary trust rule.
// Returns the full trimmed output (may contain multiple lines).
function psql(sql: string): string {
  return execFileSync(
    'docker',
    ['exec', CONTAINER, 'psql', '-U', PG_USER, '-d', PG_DB, '-t', '-A', '-c', sql],
    { encoding: 'utf8', stdio: 'pipe' },
  ).trim();
}

// Returns the first non-empty line of a psql result (for single-value queries).
function psqlFirst(sql: string): string {
  const lines = psql(sql).split('\n').map((l) => l.trim()).filter((l) => l.length > 0);
  return lines[0] ?? '';
}

// Runs a query as a specific role via SET ROLE (simulates AI or Owner).
// Returns the last non-empty line (skips the "SET" echo from SET ROLE).
function psqlAsRole(role: string, sql: string): string {
  const lines = psql(`SET ROLE ${role}; ${sql}`).split('\n').map((l) => l.trim()).filter((l) => l.length > 0);
  return lines[lines.length - 1] ?? '';
}

const DB_AVAILABLE = containerRunning();

// ---------------------------------------------------------------------------
// Test fixture: create a task in ARCHITECTURE_REVIEW state.
// Returns the task id.
// ---------------------------------------------------------------------------
function createTestTask(): string {
  const projectId = psqlFirst(
    `INSERT INTO projects (name, original_goal, current_goal) VALUES ('test-proj','g','g') RETURNING id;`,
  );
  const taskId = psqlFirst(
    `INSERT INTO tasks (project_id, goal, current_status) VALUES ('${projectId}','test-goal','ARCHITECTURE_REVIEW') RETURNING id;`,
  );
  return taskId;
}

function cleanupTestTask(taskId: string): void {
  try {
    psql(`DELETE FROM owner_decisions WHERE task_id = '${taskId}';`);
    psql(`DELETE FROM transition_requests WHERE task_id = '${taskId}';`);
    psql(`DELETE FROM tasks WHERE id = '${taskId}';`);
  } catch {
    // best-effort cleanup
  }
}

// ---------------------------------------------------------------------------
// 1. AI can create a REQUEST (request_owner_decision) and task moves to
//    WAITING_OWNER_DECISION. No owner_decisions record is created.
// ---------------------------------------------------------------------------
test('1: AI creates REQUEST -> task WAITING_OWNER_DECISION, no owner_decisions', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // AI calls request_owner_decision
    const result = psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'Approve this architecture?');`,
    );
    assert.strictEqual(result, 'WAITING_OWNER_DECISION');

    // Task is now WAITING_OWNER_DECISION
    const status = psqlFirst(`SELECT current_status FROM tasks WHERE id = '${taskId}';`);
    assert.strictEqual(status, 'WAITING_OWNER_DECISION');

    // No owner_decisions record exists yet (REQUEST != OWNER DECISION)
    const decisionCount = psqlFirst(
      `SELECT COUNT(*) FROM owner_decisions WHERE task_id = '${taskId}';`,
    );
    assert.strictEqual(decisionCount, '0');
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 2. AI cannot INSERT into owner_decisions (technical rejection).
// ---------------------------------------------------------------------------
test('2: AI INSERT into owner_decisions is technically rejected', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    assert.throws(
      () =>
        psqlAsRole(
          'policy_engine_writer',
          `INSERT INTO owner_decisions (task_id, question, selected_option, owner_identity)
           VALUES ('${taskId}', 'q', 'APPROVE', 'ai');`,
        ),
      /permission denied|must be owner|insufficient privilege/,
      'AI INSERT into owner_decisions succeeded — bypass is possible',
    );
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 3. AI cannot call resolve_owner_decision (no EXECUTE privilege).
// ---------------------------------------------------------------------------
test('3: AI cannot call resolve_owner_decision (no EXECUTE)', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // Move task to WAITING_OWNER_DECISION first (as AI, allowed)
    psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'q');`,
    );
    assert.throws(
      () =>
        psqlAsRole(
          'policy_engine_writer',
          `SELECT resolve_owner_decision('${taskId}', 'APPROVE', 'ai', 'q');`,
        ),
      /permission denied|must be owner|insufficient privilege/,
      'AI called resolve_owner_decision — bypass is possible',
    );
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 4. AI cannot approve via resolve_transition (capability check).
//    Even though the transition WAITING_OWNER_DECISION -> DECISION_APPROVED is
//    enabled, it requires capability owner_decision_manager which AI lacks.
// ---------------------------------------------------------------------------
test('4: AI cannot approve via resolve_transition (capability check)', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // Move task to WAITING_OWNER_DECISION (as AI, allowed)
    psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'q');`,
    );

    // AI creates a transition_request for WAITING_OWNER_DECISION -> DECISION_APPROVED
    const transitionId = psqlAsRole(
      'policy_engine_writer',
      `SELECT create_transition_request('${taskId}', 'WAITING_OWNER_DECISION', 'DECISION_APPROVED', 1);`,
    );

    // AI tries to resolve it — must be rejected (capability check)
    const result = psqlAsRole(
      'policy_engine_writer',
      `SELECT resolve_transition('${transitionId}', 'ai', 'ai');`,
    );
    assert.strictEqual(result, 'rejected');

    // Task must still be WAITING_OWNER_DECISION
    const status = psqlFirst(`SELECT current_status FROM tasks WHERE id = '${taskId}';`);
    assert.strictEqual(status, 'WAITING_OWNER_DECISION');
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 5. Owner APPROVE creates owner_decisions record and moves task to
//    DECISION_APPROVED (flow continues).
// ---------------------------------------------------------------------------
test('5: Owner APPROVE creates record and continues flow', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // Move task to WAITING_OWNER_DECISION (as AI)
    psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'Approve architecture?');`,
    );

    // Owner approves
    const result = psqlAsRole(
      'owner_decision_manager',
      `SELECT resolve_owner_decision('${taskId}', 'APPROVE', 'owner-1', 'Approve architecture?', 'Proceed', 'proof-token');`,
    );
    assert.strictEqual(result, 'DECISION_APPROVED');

    // owner_decisions record created
    const decision = psqlFirst(
      `SELECT selected_option || '|' || owner_identity FROM owner_decisions WHERE task_id = '${taskId}';`,
    );
    assert.strictEqual(decision, 'APPROVE|owner-1');

    // Task moved to DECISION_APPROVED
    const status = psqlFirst(`SELECT current_status FROM tasks WHERE id = '${taskId}';`);
    assert.strictEqual(status, 'DECISION_APPROVED');
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 6. Owner REJECT creates owner_decisions record and moves task back to
//    ARCHITECTURE_REVIEW (refusal returned to orchestration flow).
// ---------------------------------------------------------------------------
test('6: Owner REJECT creates record and returns task to ARCHITECTURE_REVIEW', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // Move task to WAITING_OWNER_DECISION (as AI)
    psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'Approve architecture?');`,
    );

    // Owner rejects
    const result = psqlAsRole(
      'owner_decision_manager',
      `SELECT resolve_owner_decision('${taskId}', 'REJECT', 'owner-1', 'Approve architecture?', 'Redesign', 'proof-token');`,
    );
    assert.strictEqual(result, 'ARCHITECTURE_REVIEW');

    // owner_decisions record created
    const decision = psqlFirst(
      `SELECT selected_option || '|' || owner_identity FROM owner_decisions WHERE task_id = '${taskId}';`,
    );
    assert.strictEqual(decision, 'REJECT|owner-1');

    // Task moved back to ARCHITECTURE_REVIEW
    const status = psqlFirst(`SELECT current_status FROM tasks WHERE id = '${taskId}';`);
    assert.strictEqual(status, 'ARCHITECTURE_REVIEW');
  } finally {
    cleanupTestTask(taskId);
  }
});

// ---------------------------------------------------------------------------
// 7. No Owner action -> task stays WAITING_OWNER_DECISION indefinitely.
//    (No timeout-auto-approve.)
// ---------------------------------------------------------------------------
test('7: No Owner action -> task stays WAITING_OWNER_DECISION', { skip: !DB_AVAILABLE }, () => {
  const taskId = createTestTask();
  try {
    // Move task to WAITING_OWNER_DECISION (as AI)
    psqlAsRole(
      'policy_engine_writer',
      `SELECT request_owner_decision('${taskId}', 'Approve architecture?');`,
    );

    // No Owner action. Task must remain WAITING_OWNER_DECISION.
    const status = psqlFirst(`SELECT current_status FROM tasks WHERE id = '${taskId}';`);
    assert.strictEqual(status, 'WAITING_OWNER_DECISION');

    // No owner_decisions record created.
    const decisionCount = psqlFirst(
      `SELECT COUNT(*) FROM owner_decisions WHERE task_id = '${taskId}';`,
    );
    assert.strictEqual(decisionCount, '0');
  } finally {
    cleanupTestTask(taskId);
  }
});
