DROP FUNCTION IF EXISTS resolve_transition(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS create_transition_request(UUID, TEXT, TEXT, INTEGER);
-- Роли не удаляются автоматически (могут владеть объектами вне этой
-- миграции) — оставить закомментированным:
-- DROP ROLE IF EXISTS policy_engine_writer;
-- DROP ROLE IF EXISTS devos_readonly;
