# TS-BOX-CORE-001 v0.2 — Project Memory Core: Full Schema Summary

Reference document for BOX-01-04 and future BOX tasks. This is the authoritative
field-level specification for the 12 core tables of the Project Memory Core.
Do not modify field definitions without an updated architecture decision.

## Tables

### projects
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
name TEXT NOT NULL
original_goal TEXT NOT NULL
current_goal TEXT NOT NULL
final_expected_result TEXT
status TEXT NOT NULL DEFAULT 'active'
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### stages
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
project_id UUID NOT NULL REFERENCES projects(id)
name TEXT NOT NULL
order_index INTEGER NOT NULL
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### tasks
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
project_id UUID NOT NULL REFERENCES projects(id)
stage_id UUID REFERENCES stages(id)
ptz_item_id TEXT
goal TEXT NOT NULL
current_status TEXT NOT NULL DEFAULT 'CREATED'
paused_from_status TEXT
version INTEGER NOT NULL DEFAULT 0
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### architecture_decisions
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
project_id UUID NOT NULL REFERENCES projects(id)
decision TEXT NOT NULL
rationale TEXT
affected_components TEXT[]
status TEXT NOT NULL DEFAULT 'approved'
superseded_by UUID REFERENCES architecture_decisions(id)
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### architecture_snapshots
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
project_id UUID NOT NULL REFERENCES projects(id)
architecture_decision_id UUID NOT NULL REFERENCES architecture_decisions(id)
public_apis JSONB
database_schema_ref TEXT
security_paths JSONB
dependencies JSONB
module_relations JSONB
baseline_commit_sha TEXT
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### contexts
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
task_id UUID NOT NULL REFERENCES tasks(id)
payload JSONB NOT NULL
context_hash TEXT
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### facts
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
project_id UUID NOT NULL REFERENCES projects(id)
task_id UUID REFERENCES tasks(id)
component TEXT NOT NULL
statement TEXT NOT NULL
confidence TEXT NOT NULL DEFAULT 'claimed'
    CHECK (confidence IN ('verified','claimed','inferred','disputed','obsolete'))
evidence_ref UUID
verified_by_service TEXT
commit_sha TEXT
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### evidence
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
fact_id UUID REFERENCES facts(id)
evidence_type TEXT
storage_ref TEXT
hash TEXT
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### artifacts
```sql
id UUID PRIMARY KEY DEFAULT gen_random_uuid()
task_id UUID REFERENCES tasks(id)
artifact_type TEXT
storage_ref TEXT
hash TEXT
commit_sha TEXT
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
```

### transition_requests
```sql
transition_id UUID PRIMARY KEY DEFAULT gen_random_uuid()
task_id UUID NOT NULL REFERENCES tasks(id)
from_state TEXT NOT NULL
to_state TEXT NOT NULL
from_version INTEGER NOT NULL
status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','applied','rejected'))
created_at TIMESTAMPTZ NOT NULL DEFAULT now()
resolved_at TIMESTAMPTZ
```

### allowed_transitions
```sql
id SERIAL PRIMARY KEY
from_state TEXT NOT NULL
to_state TEXT NOT NULL
enabled BOOLEAN NOT NULL DEFAULT false
required_capability TEXT
introduced_in_stage INTEGER NOT NULL
UNIQUE (from_state, to_state)
```

### audit_log
```sql
event_id BIGSERIAL PRIMARY KEY
"timestamp" TIMESTAMPTZ NOT NULL DEFAULT now()
actor_type TEXT NOT NULL
actor_id TEXT
action TEXT NOT NULL
target_type TEXT NOT NULL
target_id UUID NOT NULL
from_state TEXT
to_state_requested TEXT
result TEXT NOT NULL CHECK (result IN ('applied','rejected'))
reason TEXT
version_before INTEGER
version_after INTEGER
```

## Notes

- `gen_random_uuid()` is built into PostgreSQL 13+ (we run 17) — no
  `CREATE EXTENSION` required, do not attempt to install `pgcrypto`.

## Stage 1 active cycle (all `enabled = true`)

- CREATED → READY
- READY → IN_PROGRESS
- IN_PROGRESS → COMPLETED
- IN_PROGRESS → FAILED
- CREATED → CANCELLED
- READY → CANCELLED
- IN_PROGRESS → CANCELLED
- READY ↔ PAUSED
- IN_PROGRESS ↔ PAUSED

## Full target cycle (same table, `enabled = false`, data present, transitions disabled)

Includes states for future stages: ANALYSIS, ARCHITECTURE_REVIEW,
WAITING_OWNER_DECISION, DECISION_APPROVED, PLANNED, CODE_REVIEW, QA_TEST,
ACCEPTED, MERGED, DOCUMENTED. Each such transition carries a
`required_capability` (`owner_decision_manager` / `decision_gateway` /
`review_connector` / `merge_service`) and `introduced_in_stage` (2, 3, or 4).
