-- BOX-01-04: rollback for 001_foundation_core_schema.sql
-- Drop in reverse dependency order.

DROP TABLE IF EXISTS audit_log;
DROP TABLE IF EXISTS allowed_transitions;
DROP TABLE IF EXISTS transition_requests;
DROP TABLE IF EXISTS artifacts;
DROP TABLE IF EXISTS evidence;
DROP TABLE IF EXISTS facts;
DROP TABLE IF EXISTS contexts;
DROP TABLE IF EXISTS architecture_snapshots;
DROP TABLE IF EXISTS architecture_decisions;
DROP TABLE IF EXISTS tasks;
DROP TABLE IF EXISTS stages;
DROP TABLE IF EXISTS projects;
