// BOX-02-03: closed field list for the signed DECISION payload (RFC 8785 JCS input).
// Spec reference: docs/architecture/TS-BOX-CORE-001-v0.2-summary.md
// signature and created_at are intentionally excluded — they are not part of the signed data.

export const DECISION_PAYLOAD_FIELDS = [
  'schema_version',
  'id',
  'project_id',
  'ptz_item_id',
  'decision_version',
  'task_goal',
  'expected_result',
  'allowed_files',
  'forbidden_files',
  'allowed_dependencies',
  'forbidden_changes',
  'acceptance_criteria',
  'acceptance_scenario_ids',
  'acceptance_scenarios_hash',
  'architecture_snapshot_id',
  'owner_decision_id',
  'decision_level',
  'maximum_attempts',
  'token_budget',
  'time_budget_seconds',
  'base_commit_sha',
  'execution_plan_version',
] as const;

export type DecisionPayloadField = (typeof DECISION_PAYLOAD_FIELDS)[number];

export interface DecisionPayload {
  schema_version: number;
  id: string;
  project_id: string;
  ptz_item_id: string | null;
  decision_version: number;
  task_goal: string;
  expected_result: string | null;
  allowed_files: unknown[] | null;
  forbidden_files: unknown[] | null;
  allowed_dependencies: unknown[] | null;
  forbidden_changes: unknown[] | null;
  acceptance_criteria: Record<string, unknown> | null;
  acceptance_scenario_ids: unknown[] | null;
  acceptance_scenarios_hash: string | null;
  architecture_snapshot_id: string | null;
  owner_decision_id: string | null;
  decision_level: 'A' | 'B' | 'C';
  maximum_attempts: number;
  token_budget: number | null;
  time_budget_seconds: number | null;
  base_commit_sha: string | null;
  execution_plan_version: number | null;
}

const REQUIRED_FIELDS: readonly DecisionPayloadField[] = [
  'schema_version',
  'id',
  'project_id',
  'decision_version',
  'task_goal',
  'decision_level',
  'maximum_attempts',
];

const ALLOWED_FIELD_SET: ReadonlySet<string> = new Set(DECISION_PAYLOAD_FIELDS);

// Builds the canonical payload ONLY from whitelisted fields — extra keys on `source` cannot leak through.
export function buildCanonicalPayload(source: Record<string, unknown>): DecisionPayload {
  const result: Record<string, unknown> = {};
  for (const field of DECISION_PAYLOAD_FIELDS) {
    result[field] = field in source ? source[field] : null;
  }
  return result as unknown as DecisionPayload;
}

// Runtime guard: rejects unexpected fields and missing required fields before canonicalization.
export function assertValidDecisionPayload(obj: unknown): asserts obj is DecisionPayload {
  if (typeof obj !== 'object' || obj === null) {
    throw new Error('DecisionPayload must be an object');
  }

  const record = obj as Record<string, unknown>;
  const keys = Object.keys(record);

  for (const key of keys) {
    if (!ALLOWED_FIELD_SET.has(key)) {
      throw new Error(`Unexpected field in DecisionPayload: ${key}`);
    }
  }

  for (const key of REQUIRED_FIELDS) {
    if (!(key in record)) {
      throw new Error(`Missing required field in DecisionPayload: ${key}`);
    }
  }

  const level = record.decision_level;
  if (level !== 'A' && level !== 'B' && level !== 'C') {
    throw new Error(`Invalid decision_level: ${String(level)}`);
  }
}
