-- BOX-02-01: Decision Gateway — схема хранения объекта решения (DECISION).
-- Spec reference: docs/architecture/TS-BOX-CORE-001-v0.2-summary.md
-- Криптография, Owner Decision Manager и Cost Governor НЕ реализуются здесь.

CREATE TABLE decisions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(id),
    ptz_item_id TEXT,
    decision_version INTEGER NOT NULL DEFAULT 1,
    task_goal TEXT NOT NULL,
    expected_result TEXT,
    allowed_files JSONB,
    forbidden_files JSONB,
    allowed_dependencies JSONB,
    forbidden_changes JSONB,
    acceptance_criteria JSONB,
    acceptance_scenario_ids JSONB,
    acceptance_scenarios_hash TEXT,
    architecture_snapshot_id UUID REFERENCES architecture_snapshots(id),
    -- owner_decision_id: БЕЗ FOREIGN KEY — owner_decisions ещё не существует
    -- (создаётся в отдельной будущей задаче "Owner Decision Manager").
    owner_decision_id UUID,
    decision_level TEXT NOT NULL CHECK (decision_level IN ('A','B','C')),
    maximum_attempts INTEGER NOT NULL DEFAULT 3,
    token_budget INTEGER,
    time_budget_seconds INTEGER,
    base_commit_sha TEXT,
    execution_plan_version INTEGER,
    signature TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

REVOKE ALL ON decisions FROM PUBLIC;

GRANT SELECT ON decisions TO devos_readonly, policy_engine_writer;
GRANT INSERT ON decisions TO policy_engine_writer;

-- UPDATE/DELETE НЕ выдаются policy_engine_writer — изменение решения
-- всегда новая версия (append-only), не редактирование существующей
-- записи. Это осознанное архитектурное решение, не пропуск.
