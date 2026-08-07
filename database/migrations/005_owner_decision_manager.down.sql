-- Откат BOX-02-04 v2 (Owner Decision Manager) в обратном порядке.
-- Роль owner_decision_manager не удаляется автоматически (может владеть
-- объектами вне этой миграции) — оставить закомментированным:
-- DROP ROLE IF EXISTS owner_decision_manager;

-- 1. Отзыв прав на функции.
REVOKE EXECUTE ON FUNCTION request_owner_decision(UUID, TEXT, INTEGER) FROM policy_engine_writer;
REVOKE EXECUTE ON FUNCTION resolve_owner_decision(UUID, TEXT, TEXT, TEXT, TEXT, TEXT) FROM owner_decision_manager;
REVOKE EXECUTE ON FUNCTION actor_has_capability(TEXT, TEXT) FROM PUBLIC;

-- 2. Удаление функций.
DROP FUNCTION IF EXISTS resolve_owner_decision(UUID, TEXT, TEXT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS request_owner_decision(UUID, TEXT, INTEGER);
DROP FUNCTION IF EXISTS actor_has_capability(TEXT, TEXT);

-- 3. Восстановление исходного resolve_transition (без проверки capability)
--    из миграции 002.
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

GRANT EXECUTE ON FUNCTION resolve_transition(UUID, TEXT, TEXT) TO policy_engine_writer;

-- 4. Удаление таблицы owner_decisions.
DROP TABLE IF EXISTS owner_decisions;

-- 5. Отключение переходов Owner Decision и удаление пути отказа.
UPDATE allowed_transitions SET enabled = false
WHERE from_state = 'ARCHITECTURE_REVIEW' AND to_state = 'WAITING_OWNER_DECISION';

UPDATE allowed_transitions SET enabled = false
WHERE from_state = 'WAITING_OWNER_DECISION' AND to_state = 'DECISION_APPROVED';

DELETE FROM allowed_transitions
WHERE from_state = 'WAITING_OWNER_DECISION' AND to_state = 'ARCHITECTURE_REVIEW';
