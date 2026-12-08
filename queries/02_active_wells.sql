-- 2. Сколько скважин находится в процессе бурения сейчас?
SET search_path TO drilling, public;
SELECT CURRENT_DATE AS as_of_date, count(*) AS active_well_count
FROM wells WHERE status = 'Бурение';
