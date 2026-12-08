-- 4. Какие причины простоев дали наибольшие потери времени?
SET search_path TO drilling, public;
-- Складываем минуты простоя по причинам за выбранный период.
WITH totals AS (
    SELECT reason.reason_id, reason.reason_name,
           COALESCE(sum(e.duration_minutes) FILTER (WHERE r.report_id IS NOT NULL),0) AS total_minutes
    FROM downtime_reasons reason
    LEFT JOIN downtime_events e ON e.reason_id=reason.reason_id
    LEFT JOIN daily_reports r ON r.report_id=e.report_id
        AND r.report_date BETWEEN :'date_from'::date AND :'date_to'::date
    GROUP BY reason.reason_id, reason.reason_name
)
-- Переводим минуты в часы и присваиваем одинаковое место при равных суммах.
SELECT reason_id, reason_name, total_minutes, round(total_minutes/60.0,2) AS total_hours,
       dense_rank() OVER (ORDER BY total_minutes DESC) AS loss_rank
FROM totals ORDER BY loss_rank, reason_id;
