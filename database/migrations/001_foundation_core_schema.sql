-- BOX-01-04: Project Memory Core — full foundation schema (12 tables).
-- Spec reference: docs/architecture/TS-BOX-CORE-001-v0.2-summary.md
-- gen_random_uuid() is built into PostgreSQL 13+ (we run 17) — no CREATE EXTENSION needed.

CREATE TABLE projects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    original_goal TEXT NOT NULL,
    current_goal TEXT NOT NULL,
    final_expected_result TEXT,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE stages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    name TEXT NOT NULL,
    order_index INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    stage_id UUID REFERENCES stages(id),
    ptz_item_id TEXT,
    goal TEXT NOT NULL,
    current_status TEXT NOT NULL DEFAULT 'CREATED',
    paused_from_status TEXT,
    version INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE architecture_decisions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    decision TEXT NOT NULL,
    rationale TEXT,
    affected_components TEXT[],
    status TEXT NOT NULL DEFAULT 'approved',
    superseded_by UUID REFERENCES architecture_decisions(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE architecture_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    architecture_decision_id UUID NOT NULL REFERENCES architecture_decisions(id),
    public_apis JSONB,
    database_schema_ref TEXT,
    security_paths JSONB,
    dependencies JSONB,
    module_relations JSONB,
    baseline_commit_sha TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE contexts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id UUID NOT NULL REFERENCES tasks(id),
    payload JSONB NOT NULL,
    context_hash TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE facts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    task_id UUID REFERENCES tasks(id),
    component TEXT NOT NULL,
    statement TEXT NOT NULL,
    confidence TEXT NOT NULL DEFAULT 'claimed'
        CHECK (confidence IN ('verified','claimed','inferred','disputed','obsolete')),
    evidence_ref UUID,
    verified_by_service TEXT,
    commit_sha TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE evidence (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fact_id UUID REFERENCES facts(id),
    evidence_type TEXT,
    storage_ref TEXT,
    hash TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE artifacts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id UUID REFERENCES tasks(id),
    artifact_type TEXT,
    storage_ref TEXT,
    hash TEXT,
    commit_sha TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE transition_requests (
    transition_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id UUID NOT NULL REFERENCES tasks(id),
    from_state TEXT NOT NULL,
    to_state TEXT NOT NULL,
    from_version INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending','applied','rejected')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at TIMESTAMPTZ
);

CREATE TABLE allowed_transitions (
    id SERIAL PRIMARY KEY,
    from_state TEXT NOT NULL,
    to_state TEXT NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT false,
    required_capability TEXT,
    introduced_in_stage INTEGER NOT NULL,
    UNIQUE (from_state, to_state)
);

CREATE TABLE audit_log (
    event_id BIGSERIAL PRIMARY KEY,
    "timestamp" TIMESTAMPTZ NOT NULL DEFAULT now(),
    actor_type TEXT NOT NULL,
    actor_id TEXT,
    action TEXT NOT NULL,
    target_type TEXT NOT NULL,
    target_id UUID NOT NULL,
    from_state TEXT,
    to_state_requested TEXT,
    result TEXT NOT NULL CHECK (result IN ('applied','rejected')),
    reason TEXT,
    version_before INTEGER,
    version_after INTEGER
);

-- Stage 1 active cycle (enabled = true, introduced_in_stage = 1)
INSERT INTO allowed_transitions (from_state, to_state, enabled, required_capability, introduced_in_stage) VALUES
    ('CREATED',     'READY',       true, NULL, 1),
    ('READY',       'IN_PROGRESS', true, NULL, 1),
    ('IN_PROGRESS', 'COMPLETED',   true, NULL, 1),
    ('IN_PROGRESS', 'FAILED',      true, NULL, 1),
    ('CREATED',     'CANCELLED',   true, NULL, 1),
    ('READY',       'CANCELLED',   true, NULL, 1),
    ('IN_PROGRESS', 'CANCELLED',   true, NULL, 1),
    ('READY',       'PAUSED',      true, NULL, 1),
    ('PAUSED',      'READY',       true, NULL, 1),
    ('IN_PROGRESS', 'PAUSED',      true, NULL, 1),
    ('PAUSED',      'IN_PROGRESS', true, NULL, 1);

-- Full target cycle for future stages (enabled = false, data present, transitions disabled)
INSERT INTO allowed_transitions (from_state, to_state, enabled, required_capability, introduced_in_stage) VALUES
    ('CREATED',                  'ANALYSIS',                  false, 'decision_gateway',       2),
    ('ANALYSIS',                 'ARCHITECTURE_REVIEW',        false, 'decision_gateway',       2),
    ('ARCHITECTURE_REVIEW',      'WAITING_OWNER_DECISION',     false, 'owner_decision_manager', 2),
    ('WAITING_OWNER_DECISION',   'DECISION_APPROVED',          false, 'owner_decision_manager', 2),
    ('DECISION_APPROVED',        'PLANNED',                    false, 'decision_gateway',       2),
    ('PLANNED',                  'IN_PROGRESS',                false, 'decision_gateway',       2),
    ('IN_PROGRESS',              'CODE_REVIEW',                false, 'review_connector',       3),
    ('CODE_REVIEW',              'QA_TEST',                    false, 'review_connector',       3),
    ('QA_TEST',                  'ACCEPTED',                   false, 'review_connector',       3),
    ('ACCEPTED',                 'MERGED',                     false, 'merge_service',          4),
    ('MERGED',                   'DOCUMENTED',                 false, 'merge_service',          4);
