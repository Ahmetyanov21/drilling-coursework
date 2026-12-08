BEGIN;
SET search_path TO drilling, public;
-- Считает завершенные скважины по каждому подрядчику.
CREATE VIEW v_contractor_statistics AS
SELECT c.contractor_id, c.contractor_name,
       count(w.well_id) FILTER (WHERE w.status = 'Завершена') AS completed_well_count
FROM contractors c LEFT JOIN wells w ON w.contractor_id = c.contractor_id
GROUP BY c.contractor_id, c.contractor_name;
COMMENT ON VIEW v_contractor_statistics IS 'Число завершенных скважин подрядчика за все время';

-- Суммирует проходку по отчетам и сравнивает ее с проектной глубиной.
CREATE VIEW v_well_progress AS
SELECT w.*, COALESCE(p.drilled_meters, 0) AS current_depth,
       w.target_depth - COALESCE(p.drilled_meters, 0) AS remaining_meters,
       safe_percent(COALESCE(p.drilled_meters, 0), w.target_depth) AS depth_percent
FROM wells w LEFT JOIN (
    SELECT well_id, sum(drilled_meters) AS drilled_meters FROM daily_reports GROUP BY well_id
) p ON p.well_id = w.well_id;
COMMENT ON VIEW v_well_progress IS 'Фактическая глубина, остаток до плана и процент выполнения';

-- Показывает статус установки
CREATE OR REPLACE VIEW v_rig_status AS
SELECT r.rig_id, r.rig_number, r.model,
       CASE WHEN r.status IN ('Ремонт', 'Ликвидация') THEN r.status
            WHEN EXISTS (SELECT 1 FROM wells w WHERE w.rig_id = r.rig_id AND w.status = 'Бурение') THEN 'В работе'
            WHEN EXISTS (SELECT 1 FROM wells w WHERE w.rig_id = r.rig_id AND w.status = 'Завершена'
                         AND CURRENT_DATE BETWEEN w.actual_end_date AND w.actual_end_date + 5) THEN 'Подготовка'
            ELSE 'Ожидание' END AS status
FROM drilling_rigs r;
COMMENT ON VIEW v_rig_status IS 'Текущий статус буровой установки';

-- Находит дни фактического бурения, за которые нет суточного отчета.
CREATE VIEW v_missing_reports AS
SELECT w.well_id, w.well_number, d.report_date::date AS report_date
FROM wells w CROSS JOIN LATERAL generate_series(
    w.actual_start_date::timestamp,
    LEAST(COALESCE(w.actual_end_date, CURRENT_DATE), CURRENT_DATE)::timestamp,
    interval '1 day') d(report_date)
WHERE NOT EXISTS (SELECT 1 FROM daily_reports r WHERE r.well_id = w.well_id AND r.report_date = d.report_date::date);
COMMENT ON VIEW v_missing_reports IS 'Дни бурения без суточного отчета, включая сегодня';

COMMIT;
