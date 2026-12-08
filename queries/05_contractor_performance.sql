-- 5. Как различаются подрядчики по соблюдению сроков и доле времени простоев?
-- Соблюдение сроков считаем по скважинам, завершенным за выбранный период.
-- Простои считаем по суточным отчетам за выбранный период.
SET search_path TO drilling, public;
WITH completions AS (
    SELECT contractor_id, count(*) AS completed_in_period,
           count(*) FILTER (WHERE actual_end_date <= planned_end_date) AS on_time
    FROM wells WHERE status='Завершена'
        AND actual_end_date BETWEEN :'date_from'::date AND :'date_to'::date
    GROUP BY contractor_id
), report_totals AS (
    -- Для каждого отчета сначала считаем его простои, затем складываем по подрядчику.
    SELECT w.contractor_id, count(*) AS reported_days,
           sum((SELECT COALESCE(sum(e.duration_minutes),0)
                FROM downtime_events e WHERE e.report_id = r.report_id)) AS downtime_minutes
    FROM daily_reports r JOIN wells w ON w.well_id=r.well_id
    WHERE r.report_date BETWEEN :'date_from'::date AND :'date_to'::date
    GROUP BY w.contractor_id
), missing AS (
    -- Отдельно считаем дни, за которые отчеты не внесены.
    SELECT w.contractor_id, count(*) AS missing_report_days
    FROM v_missing_reports m JOIN wells w ON w.well_id=m.well_id
    WHERE m.report_date BETWEEN :'date_from'::date AND :'date_to'::date
    GROUP BY w.contractor_id
)
SELECT c.contractor_id, c.contractor_name, c.completed_well_count AS completed_all_time,
       COALESCE(x.completed_in_period,0) AS completed_in_period,
       safe_percent(x.on_time, x.completed_in_period) AS on_time_percent,
       COALESCE(t.reported_days,0) AS reported_days,
       COALESCE(m.missing_report_days,0) AS missing_report_days,
       COALESCE(t.downtime_minutes,0) AS downtime_minutes,
       safe_percent(t.downtime_minutes,t.reported_days::numeric*1440) AS downtime_percent
FROM v_contractor_statistics c
LEFT JOIN completions x ON x.contractor_id=c.contractor_id
LEFT JOIN report_totals t ON t.contractor_id=c.contractor_id
LEFT JOIN missing m ON m.contractor_id=c.contractor_id
ORDER BY c.completed_well_count DESC, c.contractor_id;
-- NULL означает, что процент нельзя рассчитать.
