-- Запуск после загрузки данных и до ddl/04_indexes.sql.
-- Каждый проверяемый индекс создается и откатывается отдельно.
\set ON_ERROR_STOP on
SELECT version(),CURRENT_TIMESTAMP AS measured_at;
ANALYZE drilling.daily_reports;
ANALYZE drilling.downtime_events;
-- Проверяем отбор отчетов по периоду.
\echo === B-tree: before ===
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(drilled_meters) FROM drilling.daily_reports WHERE report_date BETWEEN CURRENT_DATE-14 AND CURRENT_DATE;
CREATE INDEX experiment_reports_date ON drilling.daily_reports USING btree(report_date);
\echo === B-tree: after ===
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(drilled_meters) FROM drilling.daily_reports WHERE report_date BETWEEN CURRENT_DATE-14 AND CURRENT_DATE;
ROLLBACK;

-- Проверяем расчет суммы простоев по одному отчету.
\echo === Composite covering B-tree: before ===
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(duration_minutes) FROM drilling.downtime_events
WHERE report_id=(SELECT min(report_id) FROM drilling.downtime_events);
CREATE INDEX experiment_events_report_reason ON drilling.downtime_events(report_id,reason_id) INCLUDE(duration_minutes);
\echo === Composite covering B-tree: after ===
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(duration_minutes) FROM drilling.downtime_events
WHERE report_id=(SELECT min(report_id) FROM drilling.downtime_events);
ROLLBACK;

-- Повторяем отбор по периоду с BRIN вместо B-tree.
\echo === BRIN: before ===
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(drilled_meters) FROM drilling.daily_reports WHERE report_date BETWEEN CURRENT_DATE-14 AND CURRENT_DATE;
CREATE INDEX experiment_reports_brin ON drilling.daily_reports USING brin(report_date) WITH(pages_per_range=8);
\echo === BRIN: after ===
EXPLAIN (ANALYZE, BUFFERS) SELECT sum(drilled_meters) FROM drilling.daily_reports WHERE report_date BETWEEN CURRENT_DATE-14 AND CURRENT_DATE;
ROLLBACK;
