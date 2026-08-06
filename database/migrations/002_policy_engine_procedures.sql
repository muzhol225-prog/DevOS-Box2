-- Роли (idempotent через DO-блок)
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'devos_readonly') THEN
        CREATE ROLE devos_readonly NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'policy_engine_writer') THEN
        CREATE ROLE policy_engine_writer NOLOGIN;
    END IF;
END$$;

-- Функция 1: создание запроса перехода (status='pending')
CREATE OR REPLACE FUNCTION create_transition_request(
    p_task_id UUID,
    p_from_state TEXT,
    p_to_state TEXT,
    p_from_version INTEGER
) RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_transition_id UUID;
BEGIN
    INSERT INTO transition_requests (task_id, from_state, to_state, from_version, status)
    VALUES (p_task_id, p_from_state, p_to_state, p_from_version, 'pending')
    RETURNING transition_id INTO v_transition_id;
    RETURN v_transition_id;
END;
$$;

-- Функция 2: разрешение перехода — единственный путь изменить current_status
CREATE OR REPLACE FUNCTION resolve_transition(
    p_transition_id UUID,
    p_actor_type TEXT,
    p_actor_id TEXT
) RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_req transition_requests%ROWTYPE;
    v_task tasks%ROWTYPE;
    v_allowed allowed_transitions%ROWTYPE;
    v_result TEXT;
    v_reason TEXT;
    v_version_after INTEGER;
BEGIN
    SELECT * INTO v_req FROM transition_requests WHERE transition_id = p_transition_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'transition_id % не найден', p_transition_id;
    END IF;

    IF v_req.status <> 'pending' THEN
        RAISE EXCEPTION 'transition_id % уже разрешён (status=%), повторное применение запрещено',
            p_transition_id, v_req.status;
    END IF;

    SELECT * INTO v_task FROM tasks WHERE id = v_req.task_id FOR UPDATE;

    SELECT * INTO v_allowed FROM allowed_transitions
        WHERE from_state = v_req.from_state AND to_state = v_req.to_state;

    IF NOT FOUND OR v_allowed.enabled = false THEN
        v_result := 'rejected';
        v_reason := 'переход не разрешён или отключён (enabled=false)';
    ELSIF v_task.current_status <> v_req.from_state THEN
        v_result := 'rejected';
        v_reason := 'текущее состояние задачи не совпадает с from_state запроса';
    ELSIF v_task.version <> v_req.from_version THEN
        v_result := 'rejected';
        v_reason := 'версия задачи изменилась (конфликт параллельного изменения)';
    ELSE
        v_result := 'applied';
        v_reason := NULL;
    END IF;

    IF v_result = 'applied' THEN
        v_version_after := v_task.version + 1;
        IF v_req.to_state = 'PAUSED' THEN
            UPDATE tasks SET current_status = v_req.to_state, version = v_version_after,
                   paused_from_status = v_task.current_status WHERE id = v_task.id;
        ELSIF v_task.current_status = 'PAUSED' THEN
            UPDATE tasks SET current_status = v_req.to_state, version = v_version_after,
                   paused_from_status = NULL WHERE id = v_task.id;
        ELSE
            UPDATE tasks SET current_status = v_req.to_state, version = v_version_after
                   WHERE id = v_task.id;
        END IF;
    ELSE
        v_version_after := v_task.version;
    END IF;

    UPDATE transition_requests SET status = v_result, resolved_at = now()
           WHERE transition_id = p_transition_id;

    INSERT INTO audit_log (actor_type, actor_id, action, target_type, target_id,
        from_state, to_state_requested, result, reason, version_before, version_after)
    VALUES (p_actor_type, p_actor_id, 'resolve_transition', 'task', v_task.id,
        v_req.from_state, v_req.to_state, v_result, v_reason,
        v_task.version, v_version_after);

    RETURN v_result;
END;
$$;

-- Права доступа
REVOKE ALL ON tasks, transition_requests, allowed_transitions, audit_log,
    projects, stages, architecture_decisions, architecture_snapshots,
    contexts, facts, evidence, artifacts
FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION create_transition_request(UUID, TEXT, TEXT, INTEGER) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION resolve_transition(UUID, TEXT, TEXT) FROM PUBLIC;

GRANT SELECT ON tasks, transition_requests, allowed_transitions, audit_log,
    projects, stages, architecture_decisions, architecture_snapshots,
    contexts, facts, evidence, artifacts
TO devos_readonly, policy_engine_writer;

GRANT INSERT ON projects, stages, architecture_decisions, architecture_snapshots,
    contexts, facts, evidence, artifacts, tasks
TO policy_engine_writer;

GRANT EXECUTE ON FUNCTION create_transition_request(UUID, TEXT, TEXT, INTEGER) TO policy_engine_writer;
GRANT EXECUTE ON FUNCTION resolve_transition(UUID, TEXT, TEXT) TO policy_engine_writer;

-- ПРИМЕЧАНИЕ: policy_engine_writer НЕ получает UPDATE/DELETE на tasks,
-- transition_requests, audit_log — единственный путь изменить эти
-- таблицы — SECURITY DEFINER функции выше, выполняющиеся с правами
-- владельца схемы (той роли, что применяет эту миграцию).
