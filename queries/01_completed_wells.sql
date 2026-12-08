-- 1. Сколько скважин было пробурено за неделю, месяц или квартал?
SET search_path TO drilling, public;
WITH parameters AS (
    SELECT :'date_from'::date AS date_from, :'date_to'::date AS date_to
)
-- Считаем по фактической дате завершения.
SELECT p.date_from, p.date_to, count(w.well_id) AS completed_well_count
FROM parameters p LEFT JOIN wells w
    ON w.status = 'Завершена' AND w.actual_end_date BETWEEN p.date_from AND p.date_to
GROUP BY p.date_from, p.date_to;
