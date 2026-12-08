-- 3. Сколько метров пробурено по скважинам и месторождениям за период?
SET search_path TO drilling, public;
-- Сначала складываем проходку по каждой скважине за выбранный период.
WITH well_totals AS (
    SELECT w.well_id, w.well_number, f.field_id, f.field_name,
           COALESCE(sum(r.drilled_meters), 0) AS drilled_meters
    FROM wells w JOIN well_pads p ON p.pad_id = w.pad_id
    JOIN oil_fields f ON f.field_id = p.field_id
    LEFT JOIN daily_reports r ON r.well_id = w.well_id
        AND r.report_date BETWEEN :'date_from'::date AND :'date_to'::date
    GROUP BY w.well_id, w.well_number, f.field_id, f.field_name
)
-- Оконная функция добавляет к строке скважины общий итог ее месторождения.
SELECT well_id, well_number, field_id, field_name, drilled_meters,
       sum(drilled_meters) OVER (PARTITION BY field_id) AS field_drilled_meters
FROM well_totals ORDER BY field_id, well_id;
