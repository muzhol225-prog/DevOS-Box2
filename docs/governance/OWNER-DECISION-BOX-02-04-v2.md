# OWNER DECISION — BOX-02-04 v2 (Owner Decision Manager)

**Дата:** 2026-08-07
**Статус:** APPROVED (решение Owner)
**Относится к:** BOX-02-04 v2 — Owner Decision Manager
**Основание:** ТЗ-BOX-002 §3.8, PROJECT PASSPORT §6/§12, TS-BOX-BUILD-001 BOX-02-03/02-04

---

## 1. Решение Owner по способу аутентификации

Для текущего DevOS Box2 **НЕ использовать**:

- email-коды;
- TOTP / Google Authenticator;
- WebAuthn / FIDO2;
- YubiKey;
- любые дополнительные внешние способы аутентификации.

**Причина:** DevOS Box2 на текущем этапе — локальная система одного Owner, а не
публичный многопользовательский продукт. Внешние механизмы аутентификации
несоразмерны модели угроз «локальная машина, один Owner» (PROJECT PASSPORT §5).

---

## 2. Механизм Owner Decision (минимальный, для локального DevOS Box2)

1. Когда AI/Executor доходит до действия, которое по правилам DevOS требует
   Owner Decision, выполнение должно остановиться.
2. AI **НЕ создаёт** запись в `owner_decisions` — даже со статусом pending.
   AI может только:
   - сформировать запрос на решение;
   - перевести задачу в `WAITING_OWNER_DECISION`;
   - показать Owner вопрос и варианты.
3. Состояние задачи: `WAITING_OWNER_DECISION`.
4. Owner получает явный запрос в интерфейсе: `APPROVE` / `REJECT`.
5. Запись `owner_decisions` создаётся **ТОЛЬКО** после явного действия Owner:
   `APPROVE` или `REJECT`.
6. `APPROVE`: разрешает продолжить конкретное ожидающее действие.
7. `REJECT`: запрещает действие и возвращает отказ в orchestration flow.
8. Если Owner ничего не нажал:
   - `owner_decisions` **не создаётся**;
   - задача остаётся `WAITING_OWNER_DECISION`.
   Никакого timeout-auto-approve. Никакого обхода.
9. **REQUEST ≠ OWNER DECISION.** Запрос на решение — это не решение Owner.
10. AI/Executor не имеет права самостоятельно создавать APPROVE/REJECT и не
    имеет права обходить Owner Decision.
11. Реализуется только минимальный механизм, необходимый для локального DevOS
    Box2. Не превращать в публичную IAM/authentication-систему. Не добавлять
    функциональность «на будущее».

---

## 3. Scope (что реализуется)

- Таблица `owner_decisions` (запись решений Owner). Запись создаётся **ТОЛЬКО**
  после явного действия Owner (`APPROVE` / `REJECT`). AI не создаёт запись даже
  со статусом pending.
- Механизм перехода задачи в `WAITING_OWNER_DECISION` (AI может перевести задачу
  и сформировать запрос на решение) и из него в `DECISION_APPROVED` (APPROVE)
  или возврат отказа (REJECT).
- Запрет AI/Executor на самостоятельное создание APPROVE/REJECT и на создание
  записи `owner_decisions`.
- Отсутствие timeout-auto-approve: без действия Owner задача остаётся
  `WAITING_OWNER_DECISION`, а `owner_decisions` не создаётся.

## 4. Out of scope (что НЕ реализуется)

- WebAuthn/FIDO2, TOTP, email-коды, YubiKey, любые внешние аутентификаторы.
- Публичная IAM/authentication-система.
- Многопользовательская модель.
- Функциональность «на будущее».

---

## 5. Соответствие Source of Truth

- ТЗ-BOX-002 §3.8: Owner Decision Manager — отдельный сервис; AI-коннекторы не
  имеют технического доступа к созданию записи `owner_decisions`.
- PROJECT PASSPORT §4: WebAuthn/FIDO2, N-of-M, break-glass не переносятся без
  обоснования соразмерности — соблюдено (не используются).
- PROJECT PASSPORT §12: PRE-BOX CHECK пройден (все 6 вопросов отвечены уверенно).
- TS-BOX-BUILD-001 BOX-02-04: реализация выбранного варианта аутентификации.
- Существующие APPROVED компоненты (Decision Gateway, Policy Engine, Ed25519)
  НЕ переписываются — используются как есть.
