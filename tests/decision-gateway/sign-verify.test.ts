// BOX-02-03: canonicalization determinism (5b) and full sign/verify cycle with whitelist enforcement (5c).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { generateKeyPairSync } from 'node:crypto';
import canonicalize from 'canonicalize';
import { signDecision } from '../../src/decision-gateway/sign.js';
import { verifyDecision } from '../../src/decision-gateway/verify.js';

function makeTestKeyPair(): { privateKeyPath: string; publicKeyPath: string } {
  const dir = mkdtempSync(join(tmpdir(), 'decision-gateway-test-'));
  const { privateKey, publicKey } = generateKeyPairSync('ed25519');
  const privateKeyPath = join(dir, 'private.pem');
  const publicKeyPath = join(dir, 'public.pem');
  writeFileSync(privateKeyPath, privateKey.export({ format: 'pem', type: 'pkcs8' }) as string);
  writeFileSync(publicKeyPath, publicKey.export({ format: 'pem', type: 'spki' }) as string);
  return { privateKeyPath, publicKeyPath };
}

const basePayload: Record<string, unknown> = {
  schema_version: 1,
  id: '11111111-1111-1111-1111-111111111111',
  project_id: '22222222-2222-2222-2222-222222222222',
  ptz_item_id: null,
  decision_version: 1,
  task_goal: 'Implement decision signature',
  expected_result: null,
  allowed_files: null,
  forbidden_files: null,
  allowed_dependencies: null,
  forbidden_changes: null,
  acceptance_criteria: null,
  acceptance_scenario_ids: null,
  acceptance_scenarios_hash: null,
  architecture_snapshot_id: null,
  owner_decision_id: null,
  decision_level: 'B',
  maximum_attempts: 3,
  token_budget: null,
  time_budget_seconds: null,
  base_commit_sha: null,
  execution_plan_version: null,
};

test('5b: canonicalize() is deterministic regardless of key insertion order', () => {
  const reversedPayload = Object.fromEntries(Object.entries(basePayload).reverse());

  const canonA = canonicalize(basePayload);
  const canonB = canonicalize(reversedPayload);

  assert.strictEqual(canonA, canonB);
});

test('5c: signDecision -> verifyDecision full cycle succeeds for an untampered payload', () => {
  const { privateKeyPath, publicKeyPath } = makeTestKeyPair();
  const signature = signDecision(basePayload, privateKeyPath);

  assert.strictEqual(verifyDecision(basePayload, signature, publicKeyPath), true);
});

test('5c: verifyDecision fails when a payload field is changed after signing', () => {
  const { privateKeyPath, publicKeyPath } = makeTestKeyPair();
  const signature = signDecision(basePayload, privateKeyPath);

  const tamperedPayload = { ...basePayload, task_goal: 'Tampered goal' };
  assert.strictEqual(verifyDecision(tamperedPayload, signature, publicKeyPath), false);
});

test('5c: signDecision rejects a payload with an injected extra field', () => {
  const { privateKeyPath } = makeTestKeyPair();
  const withInjectedField = { ...basePayload, injected_field: 'malicious' };

  assert.throws(
    () => signDecision(withInjectedField, privateKeyPath),
    /Unexpected field in DecisionPayload: injected_field/,
  );
});

test('5c: signDecision rejects a payload missing a required field', () => {
  const { privateKeyPath } = makeTestKeyPair();
  const { task_goal, ...withoutTaskGoal } = basePayload;

  assert.throws(
    () => signDecision(withoutTaskGoal, privateKeyPath),
    /Missing required field in DecisionPayload: task_goal/,
  );
});
