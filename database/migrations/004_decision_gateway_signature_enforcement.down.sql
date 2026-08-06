-- Откат BOX-02-03 в обратном порядке. Роль decision_gateway_writer не удаляется автоматически.

ALTER TABLE decisions DROP CONSTRAINT IF EXISTS decisions_signature_format_check;

ALTER TABLE decisions ALTER COLUMN signature DROP NOT NULL;

REVOKE INSERT ON decisions FROM decision_gateway_writer;
REVOKE SELECT ON decisions FROM decision_gateway_writer;

GRANT INSERT ON decisions TO policy_engine_writer;
