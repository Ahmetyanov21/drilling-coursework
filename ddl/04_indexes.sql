-- Дополнительные индексы для отчетов и простоев.
BEGIN;
-- B-tree для отбора отчетов по диапазону дат.
CREATE INDEX idx_reports_date ON drilling.daily_reports USING btree (report_date);
-- Составной B-tree по отчету и причине. Длительность хранится в индексе для расчета суммы.
CREATE INDEX idx_events_report_reason ON drilling.downtime_events USING btree (report_id, reason_id) INCLUDE (duration_minutes);
-- BRIN по датам отчетов. Один диапазон индекса охватывает восемь страниц таблицы.
CREATE INDEX idx_reports_date_brin ON drilling.daily_reports USING brin (report_date) WITH (pages_per_range=8);
COMMENT ON INDEX drilling.idx_reports_date IS 'B-tree для отбора отчетов по периоду';
COMMENT ON INDEX drilling.idx_events_report_reason IS 'Поиск простоев по отчету и причине с доступом к длительности';
COMMENT ON INDEX drilling.idx_reports_date_brin IS 'BRIN по датам суточных отчетов';
COMMIT;
