-- Проверяем объем, даты, простои и комментарии к полям на загруженных данных.
\set ON_ERROR_STOP on
SET search_path TO drilling, public;
DO $$
BEGIN
    IF (SELECT count(*) FROM daily_reports) < 1000 THEN RAISE EXCEPTION 'Меньше 1000 отчетов'; END IF;
    IF EXISTS (SELECT 1 FROM downtime_events GROUP BY report_id HAVING sum(duration_minutes)>1440) THEN
        RAISE EXCEPTION 'Превышена длительность простоев'; END IF;
    IF EXISTS (SELECT 1 FROM daily_reports r JOIN wells w USING(well_id)
        WHERE r.report_date < w.actual_start_date OR r.report_date>COALESCE(w.actual_end_date,CURRENT_DATE)) THEN
        RAISE EXCEPTION 'Отчеты вне фактического периода'; END IF;
    IF EXISTS (SELECT 1 FROM v_well_progress WHERE status='Завершена'
        AND current_depth NOT BETWEEN target_depth*0.95 AND target_depth*1.05) THEN
        RAISE EXCEPTION 'Учебная итоговая проходка отклоняется от проектной больше чем на 5%%'; END IF;
    IF (SELECT count(*) FILTER (WHERE current_depth>target_depth)*10 > count(*)
        FROM v_well_progress WHERE status='Завершена') THEN
        RAISE EXCEPTION 'Перебуривание должно встречаться максимум у 10%% завершенных учебных скважин'; END IF;
    IF EXISTS (SELECT 1 FROM wells a JOIN wells b ON a.rig_id=b.rig_id AND a.well_id<b.well_id
        WHERE a.actual_start_date IS NOT NULL AND b.actual_start_date IS NOT NULL AND
        daterange(a.actual_start_date,a.actual_end_date+6,'[)') && daterange(b.actual_start_date,b.actual_end_date+6,'[)')) THEN
        RAISE EXCEPTION 'Пересечение фактических работ установок'; END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns c WHERE c.table_schema='drilling' AND
        col_description((quote_ident(c.table_schema)||'.'||quote_ident(c.table_name))::regclass,c.ordinal_position) IS NULL
        AND c.table_name IN (SELECT tablename FROM pg_tables WHERE schemaname='drilling')) THEN
        RAISE EXCEPTION 'Есть поле без комментария'; END IF;
    RAISE NOTICE 'PASS: >=1000 отчетов, простои, даты, фактические назначения, комментарии всех полей';
END $$;
-- Выводим контрольные количества и результаты расчетов.
SELECT 'wells' AS entity,count(*) FROM wells
UNION ALL SELECT 'daily_reports',count(*) FROM daily_reports
UNION ALL SELECT 'downtime_events',count(*) FROM downtime_events;
SELECT status,count(*) FROM wells GROUP BY status ORDER BY status;
SELECT * FROM v_contractor_statistics ORDER BY completed_well_count DESC,contractor_id;
SELECT count(*) AS intentionally_missing_report_days FROM v_missing_reports;
SELECT safe_percent(NULL,10) AS null_case,safe_percent(10,0) AS zero_case,safe_percent(1,4) AS normal_case;
