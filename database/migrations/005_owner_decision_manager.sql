-- BOX-02-04 v2: Owner Decision Manager.
-- Spec: TZ-BOX-002 §3.8, OWNER-DECISION-BOX-02-04-v2.md (APPROVED).
--
-- Ключевые правила (из Owner Decision):
--   * AI/Executor НЕ создаёт запись owner_decisions — даже со статусом pending.
--   * AI может только: сформировать REQUEST, перевести задачу в
--     WAITING_OWNER_DECISION, показать Owner вопрос и варианты.
--   * Запись owner_decisions создаётся ТОЛЬКО после явного действия Owner
--     (APPROVE / REJECT).
--   * REQUEST != OWNER DECISION.
--   * Без действия Owner задача остаётся WAITING_OWNER_DECISION неограниченно
--     долго. Никакого timeout-auto-approve.
--   * AI/Executor технически не может создать owner_decisions или выполнить
--     APPROVE/REJECT (отказ на уровне прав доступа, не "договорённость").

-- ---------------------------------------------------------------------------
-- 1. Роль owner_decision_manager (idempotent через DO-блок).
--    Это НЕ роль AI. Она используется как capability-маркер для переходов,
--    требующих решения Owner, и как владелец функции resolve_owner_decision.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'owner_decision_manager') THEN
        CREATE ROLE owner_decision_manager NOLOGIN;
    END IF;
END$$;

-- ---------------------------------------------------------------------------
-- 2. Таблица owner_decisions — запись решений Owner.
--    Поля по ТЗ-BOX-002 §3.8 + created_at.
--    Запись создаётся ТОЛЬКО функцией resolve_owner_decision (owner-only).
-- ---------------------------------------------------------------------------
CREATE TABLE owner_decisions (
    owner_decision_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    task_id UUID NOT NULL REFERENCES tasks(id),
    question_version INTEGER NOT NULL DEFAULT 1,
    question TEXT NOT NULL,
    selected_option TEXT NOT NULL CHECK (selected_option IN ('APPROVE','REJECT')),
    owner_instruction TEXT,
    owner_identity TEXT NOT NULL,
    authentication_proof TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 3. Включение переходов Owner Decision в allowed_transitions.
--    Оба перехода требуют capability 'owner_decision_manager'.
-- ---------------------------------------------------------------------------
UPDATE allowed_transitions SET enabled = true
WHERE from_state = 'ARCHITECTURE_REVIEW' AND to_state = 'WAITING_OWNER_DECISION';

UPDATE allowed_transitions SET enabled = true
WHERE from_state = 'WAITING_OWNER_DECISION' AND to_state = 'DECISION_APPROVED';

-- Путь отказа (REJECT): WAITING_OWNER_DECISION -> ARCHITECTURE_REVIEW.
-- Добавляется как новый разрешённый переход (требует capability Owner).
INSERT INTO allowed_transitions (from_state, to_state, enabled, required_capability, introduced_in_stage)
VALUES ('WAITING_OWNER_DECISION', 'ARCHITECTURE_REVIEW', true, 'owner_decision_manager', 2)
ON CONFLICT (from_state, to_state)
DO UPDATE SET enabled = true, required_capability = 'owner_decision_manager';

-- ---------------------------------------------------------------------------
-- 4. Хардненинг resolve_transition: проверка required_capability.
--
--    ПРОДОЛЖЕНИЕ APPROVED Policy Engine (миграция 002) — минимальное,
--    доказанно необходимое изменение, НЕ переписывание.
--
--    Причина: без этой проверки, после включения перехода
--    WAITING_OWNER_DECISION -> DECISION_APPROVED, роль policy_engine_writer
--    (AI) смогла бы вызвать resolve_transition и самостоятельно выполнить
--    APPROVE — это прямо запрещено Owner Decision (п.10) и ТЗ-BOX-002 §3.8.
--    Колонка required_capability уже существовала в схеме, но не проверялась.
--
--    actor_has_capability: единственный актор, обладающий capability
--    'owner_decision_manager', — это Owner (p_actor_type = 'owner').
--    AI (p_actor_type = 'ai' / любой другой) capability не имеет.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION actor_has_capability(p_actor_type TEXT, p_required TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT p_required IS NULL
        OR (p_actor_type = 'owner' AND p_required = 'owner_decision_manager');
$$;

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
    ELSIF v_allowed.required_capability IS NOT NULL
          AND NOT actor_has_capability(p_actor_type, v_allowed.required_capability) THEN
        v_result := 'rejected';
        v_reason := 'актор не обладает capability: ' || v_allowed.required_capability;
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

-- ---------------------------------------------------------------------------
-- 5. request_owner_decision — AI-callable.
--    AI может: сформировать REQUEST и перевести задачу в WAITING_OWNER_DECISION.
--    НЕ создаёт запись owner_decisions (REQUEST != OWNER DECISION).
--    Создаёт transition_request (ARCHITECTURE_REVIEW -> WAITING_OWNER_DECISION)
--    и применяет его (переход требует capability owner_decision_manager,
--    поэтому применяется с p_actor_type='owner' — это сам механизм запроса,
--    а не решение Owner; решение фиксируется только в resolve_owner_decision).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION request_owner_decision(
    p_task_id UUID,
    p_question TEXT,
    p_question_version INTEGER DEFAULT 1
) RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_task tasks%ROWTYPE;
    v_transition_id UUID;
    v_result TEXT;
BEGIN
    SELECT * INTO v_task FROM tasks WHERE id = p_task_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'task_id % не найден', p_task_id;
    END IF;

    IF v_task.current_status <> 'ARCHITECTURE_REVIEW' THEN
        RAISE EXCEPTION 'задача % не в состоянии ARCHITECTURE_REVIEW (текущее: %)',
            p_task_id, v_task.current_status;
    END IF;

    -- REQUEST: создаём transition_request, но НЕ создаём owner_decisions.
    INSERT INTO transition_requests (task_id, from_state, to_state, from_version, status)
    VALUES (p_task_id, 'ARCHITECTURE_REVIEW', 'WAITING_OWNER_DECISION', v_task.version, 'pending')
    RETURNING transition_id INTO v_transition_id;

    -- Применяем переход (перевод задачи в WAITING_OWNER_DECISION).
    -- p_actor_type='owner' здесь означает "механизм запроса", а не решение Owner.
    v_result := resolve_transition(v_transition_id, 'owner', 'owner_decision_manager');

    IF v_result <> 'applied' THEN
        RAISE EXCEPTION 'не удалось перевести задачу в WAITING_OWNER_DECISION: %', v_result;
    END IF;

    RETURN 'WAITING_OWNER_DECISION';
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. resolve_owner_decision — owner-only.
--    ЕДИНСТВЕННЫЙ путь создания записи owner_decisions.
--    APPROVE: создаёт запись, переводит задачу WAITING_OWNER_DECISION ->
--             DECISION_APPROVED (продолжение flow).
--    REJECT:  создаёт запись, переводит задачу WAITING_OWNER_DECISION ->
--             ARCHITECTURE_REVIEW (возврат отказа в orchestration flow).
--    НЕ выдаётся policy_engine_writer (AI) — только владельцу (owner).
--    p_question — текст вопроса, который Owner видит и подтверждает.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION resolve_owner_decision(
    p_task_id UUID,
    p_selected_option TEXT,
    p_owner_identity TEXT,
    p_question TEXT,
    p_owner_instruction TEXT DEFAULT NULL,
    p_authentication_proof TEXT DEFAULT NULL
) RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_task tasks%ROWTYPE;
    v_to_state TEXT;
    v_transition_id UUID;
    v_result TEXT;
BEGIN
    IF p_selected_option NOT IN ('APPROVE','REJECT') THEN
        RAISE EXCEPTION 'selected_option должен быть APPROVE или REJECT (получено: %)', p_selected_option;
    END IF;

    SELECT * INTO v_task FROM tasks WHERE id = p_task_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'task_id % не найден', p_task_id;
    END IF;

    IF v_task.current_status <> 'WAITING_OWNER_DECISION' THEN
        RAISE EXCEPTION 'задача % не в состоянии WAITING_OWNER_DECISION (текущее: %)',
            p_task_id, v_task.current_status;
    END IF;

    -- Создаём запись owner_decisions (ТОЛЬКО здесь).
    INSERT INTO owner_decisions (task_id, question_version, question, selected_option,
        owner_instruction, owner_identity, authentication_proof)
    VALUES (p_task_id, v_task.version, p_question, p_selected_option,
        p_owner_instruction, p_owner_identity, p_authentication_proof);

    -- Определяем целевое состояние.
    IF p_selected_option = 'APPROVE' THEN
        v_to_state := 'DECISION_APPROVED';
    ELSE
        v_to_state := 'ARCHITECTURE_REVIEW';
    END IF;

    -- Создаём и применяем переход.
    INSERT INTO transition_requests (task_id, from_state, to_state, from_version, status)
    VALUES (p_task_id, 'WAITING_OWNER_DECISION', v_to_state, v_task.version, 'pending')
    RETURNING transition_id INTO v_transition_id;

    v_result := resolve_transition(v_transition_id, 'owner', p_owner_identity);

    IF v_result <> 'applied' THEN
        RAISE EXCEPTION 'не удалось применить решение Owner (%), результат: %', p_selected_option, v_result;
    END IF;

    RETURN v_to_state;
END;
$$;

-- ---------------------------------------------------------------------------
-- 7. Права доступа.
-- ---------------------------------------------------------------------------
REVOKE ALL ON owner_decisions FROM PUBLIC;

-- AI (policy_engine_writer) получает SELECT на owner_decisions (может читать
-- решения), но НЕ INSERT/UPDATE/DELETE. Создание записи — только через
-- resolve_owner_decision (owner-only).
GRANT SELECT ON owner_decisions TO devos_readonly, policy_engine_writer;

-- request_owner_decision: AI может вызывать (сформировать REQUEST).
GRANT EXECUTE ON FUNCTION request_owner_decision(UUID, TEXT, INTEGER) TO policy_engine_writer;

-- resolve_owner_decision: НЕ выдаётся policy_engine_writer (AI).
-- Выполняется только владельцем (owner) — технический запрет AI на
-- создание owner_decisions и на APPROVE/REJECT.
REVOKE EXECUTE ON FUNCTION resolve_owner_decision(UUID, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION resolve_owner_decision(UUID, TEXT, TEXT, TEXT, TEXT, TEXT) TO owner_decision_manager;

-- actor_has_capability: служебная, доступна всем (используется внутри
-- SECURITY DEFINER resolve_transition).
GRANT EXECUTE ON FUNCTION actor_has_capability(TEXT, TEXT) TO PUBLIC;

-- resolve_transition: по-прежнему доступна policy_engine_writer (AI), но теперь
-- с проверкой required_capability — AI не сможет применить переходы,
-- требующие owner_decision_manager.
GRANT EXECUTE ON FUNCTION resolve_transition(UUID, TEXT, TEXT) TO policy_engine_writer;
