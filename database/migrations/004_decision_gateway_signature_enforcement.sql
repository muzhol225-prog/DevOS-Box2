-- BOX-02-03: Decision Gateway — вводит подпись DECISION как обязательное поле
-- и передаёт право INSERT в decisions от policy_engine_writer к decision_gateway_writer.
-- Spec reference: docs/architecture/TS-BOX-CORE-001-v0.2-summary.md

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'decision_gateway_writer') THEN
        CREATE ROLE decision_gateway_writer NOLOGIN;
    END IF;
END$$;

REVOKE INSERT ON decisions FROM policy_engine_writer;

GRANT SELECT ON decisions TO decision_gateway_writer;
GRANT INSERT ON decisions TO decision_gateway_writer;

ALTER TABLE decisions ALTER COLUMN signature SET NOT NULL;

-- Формат: "ed25519:<base64 подписи>:<schema_version>" И decoded(base64) ровно 64 байта
-- (размер подписи Ed25519 из RFC 8032) — не только структура строки, но и точный размер.
ALTER TABLE decisions ADD CONSTRAINT decisions_signature_format_check
CHECK (
    signature ~ '^ed25519:[A-Za-z0-9+/]+=*:[0-9]+$'
    AND octet_length(
        decode(split_part(signature, ':', 2), 'base64')
    ) = 64
);
