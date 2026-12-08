    -- Заполняем витрину данными из рабочей схемы.
    BEGIN;
    -- Загружаем исходные названия подрядчиков.
    SELECT mart.load_contractor_snapshot(CURRENT_DATE-1100,
        jsonb_agg(jsonb_build_object('contractor_id',contractor_id,'contractor_name',contractor_name)))
    FROM drilling.contractors;

    -- Меняем название в рабочей таблице и загружаем новый снимок.
    UPDATE drilling.contractors
    SET contractor_name = 'Учебный подрядчик 1'
    WHERE contractor_name = 'БурСервис';
    SELECT mart.load_contractor_snapshot(CURRENT_DATE-200,
        jsonb_agg(jsonb_build_object('contractor_id',contractor_id,'contractor_name',contractor_name)))
    FROM drilling.contractors;

    -- Готовим справочники дат и скважин для отчетов.
    INSERT INTO mart.dim_date(date_key,calendar_year,calendar_quarter,calendar_month,iso_week)
    SELECT DISTINCT report_date,extract(year FROM report_date)::integer,extract(quarter FROM report_date)::integer,
        extract(month FROM report_date)::integer,extract(week FROM report_date)::integer FROM drilling.daily_reports;
    INSERT INTO mart.dim_well(well_id,well_number,field_name,region,pad_number,rig_number)
    SELECT w.well_id,w.well_number,f.field_name,f.region,p.pad_number,r.rig_number
    FROM drilling.wells w JOIN drilling.well_pads p USING(pad_id) JOIN drilling.oil_fields f USING(field_id)
    LEFT JOIN drilling.drilling_rigs r USING(rig_id);

    -- Добавляем по строке на отчет и выбираем версию подрядчика на дату отчета.
    INSERT INTO mart.fact_daily_drilling(report_id,date_key,well_id,contractor_key,drilled_meters,downtime_minutes,downtime_event_count)
    SELECT r.report_id,r.report_date,r.well_id,dc.contractor_key,r.drilled_meters,
        COALESCE(e.minutes,0)::integer,COALESCE(e.events,0)::integer
    FROM drilling.daily_reports r JOIN drilling.wells w USING(well_id)
    JOIN mart.dim_contractor dc ON dc.contractor_id=w.contractor_id
        AND r.report_date>=dc.valid_from AND (dc.valid_to IS NULL OR r.report_date<dc.valid_to)
    LEFT JOIN (SELECT report_id,sum(duration_minutes) AS minutes,count(*) AS events
        FROM drilling.downtime_events GROUP BY report_id) e ON e.report_id=r.report_id;
    ANALYZE mart.fact_daily_drilling;
    COMMIT;
