\set ON_ERROR_STOP on
-- Сверяем отчеты и суммы с рабочей схемой, проверяем даты версий подрядчиков.
DO $$ BEGIN
    IF (SELECT count(*) FROM drilling.daily_reports)<>(SELECT count(*) FROM mart.fact_daily_drilling) THEN
        RAISE EXCEPTION 'Витрина потеряла или продублировала отчеты'; END IF;
    IF EXISTS (SELECT 1 FROM mart.fact_daily_drilling f
        LEFT JOIN drilling.daily_reports r USING(report_id)
        WHERE r.report_id IS NULL OR f.well_id<>r.well_id OR f.date_key<>r.report_date) THEN
        RAISE EXCEPTION 'Скважина или дата факта не совпадает с исходным отчетом'; END IF;
    IF (SELECT sum(drilled_meters) FROM drilling.daily_reports)<>(SELECT sum(drilled_meters) FROM mart.fact_daily_drilling) THEN
        RAISE EXCEPTION 'Не совпадают метры'; END IF;
    IF (SELECT sum(duration_minutes) FROM drilling.downtime_events)<>(SELECT sum(downtime_minutes) FROM mart.fact_daily_drilling) THEN
        RAISE EXCEPTION 'Не совпадают минуты'; END IF;
    IF EXISTS (SELECT 1 FROM mart.dim_contractor a JOIN mart.dim_contractor b
        ON a.contractor_id=b.contractor_id AND a.contractor_key<b.contractor_key
        WHERE daterange(a.valid_from,a.valid_to,'[)') && daterange(b.valid_from,b.valid_to,'[)')) THEN
        RAISE EXCEPTION 'Пересекаются версии SCD-2'; END IF;
    IF EXISTS (SELECT 1 FROM mart.fact_daily_drilling f JOIN mart.dim_contractor d USING(contractor_key)
        WHERE f.date_key<d.valid_from OR (d.valid_to IS NOT NULL AND f.date_key>=d.valid_to)) THEN
        RAISE EXCEPTION 'Факт ссылается на неправильную историческую версию'; END IF;
    IF NOT EXISTS(SELECT 1 FROM mart.dim_contractor GROUP BY contractor_id HAVING count(*)=2) THEN
        RAISE EXCEPTION 'Нет демонстрации второй версии SCD-2'; END IF;
    RAISE NOTICE 'PASS: витрина, зерно, суммы и границы SCD-2';
END $$;
-- Проверяем, что повторная загрузка тех же названий не создает новые версии.
BEGIN;
DO $$ DECLARE changed integer; BEGIN
    SELECT mart.load_contractor_snapshot(CURRENT_DATE,
        jsonb_agg(jsonb_build_object('contractor_id',contractor_id,'contractor_name',contractor_name)))
    INTO changed FROM drilling.contractors;
    IF changed<>0 THEN RAISE EXCEPTION 'Повтор неизмененного снимка создал новые версии'; END IF;
END $$;
ROLLBACK;
