-- Таблицы аналитической витрины.
BEGIN;
CREATE SCHEMA mart;
-- Календарные признаки отчетной даты для группировки.
CREATE TABLE mart.dim_date (
    date_key date PRIMARY KEY,
    calendar_year integer NOT NULL,
    calendar_quarter integer NOT NULL CHECK(calendar_quarter BETWEEN 1 AND 4),
    calendar_month integer NOT NULL CHECK(calendar_month BETWEEN 1 AND 12),
    iso_week integer NOT NULL CHECK(iso_week BETWEEN 1 AND 53)
);
-- Скважина и ее привязка к кусту, месторождению и установке.
CREATE TABLE mart.dim_well (
    well_id integer PRIMARY KEY,
    well_number text NOT NULL,
    field_name text NOT NULL,
    region text NOT NULL,
    pad_number text NOT NULL,
    rig_number text
);
-- История названий подрядчиков с датами действия каждой версии.
CREATE TABLE mart.dim_contractor (
    contractor_key integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    contractor_id integer NOT NULL,
    contractor_name text NOT NULL,
    valid_from date NOT NULL,
    valid_to date,
    is_current boolean NOT NULL,
    UNIQUE(contractor_id,valid_from),
    CHECK(valid_to > valid_from),
    CHECK(is_current = (valid_to IS NULL))
);
CREATE UNIQUE INDEX dim_contractor_current ON mart.dim_contractor(contractor_id) WHERE is_current;
-- Одна строка на суточный отчет с проходкой и итогами простоев.
CREATE TABLE mart.fact_daily_drilling (
    report_id integer PRIMARY KEY,
    date_key date NOT NULL REFERENCES mart.dim_date,
    well_id integer NOT NULL REFERENCES mart.dim_well (well_id),
    contractor_key integer NOT NULL REFERENCES mart.dim_contractor,
    drilled_meters numeric(10,2) NOT NULL CHECK(drilled_meters>=0),
    downtime_minutes integer NOT NULL CHECK(downtime_minutes BETWEEN 0 AND 1440),
    downtime_event_count integer NOT NULL CHECK(downtime_event_count>=0),
    UNIQUE(well_id,date_key)
);
COMMENT ON TABLE mart.fact_daily_drilling IS 'Одна строка на каждый внесенный суточный отчет';
COMMENT ON TABLE mart.dim_contractor IS 'История названий подрядчиков с периодами действия';
COMMENT ON TABLE mart.dim_well IS 'Скважины с текущими данными о кустах и месторождениях';
COMMENT ON TABLE mart.dim_date IS 'Календарь дат суточных отчетов';

-- При смене названия закрывает старую версию подрядчика и добавляет новую.
CREATE FUNCTION mart.load_contractor_snapshot(snapshot_date date, snapshot jsonb) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE item record; current_row mart.dim_contractor%ROWTYPE; changed integer:=0;
BEGIN
    IF snapshot_date IS NULL OR NOT isfinite(snapshot_date) OR snapshot IS NULL
       OR jsonb_typeof(snapshot)<>'array' THEN RAISE EXCEPTION 'Нужны конечная дата и JSON-массив снимка'; END IF;
    -- Загружаем версии подрядчиков по очереди с блокировкой таблицы.
    LOCK TABLE mart.dim_contractor IN SHARE ROW EXCLUSIVE MODE;
    FOR item IN SELECT * FROM jsonb_to_recordset(snapshot) AS x(contractor_id integer,contractor_name text) LOOP
        IF item.contractor_id IS NULL OR item.contractor_name IS NULL OR btrim(item.contractor_name)='' THEN
            RAISE EXCEPTION 'Неполная строка снимка'; END IF;
        SELECT * INTO current_row FROM mart.dim_contractor
        WHERE contractor_id=item.contractor_id AND is_current;
        IF FOUND THEN
            IF snapshot_date < current_row.valid_from THEN RAISE EXCEPTION 'Снимки загружаются по возрастанию дат'; END IF;
            IF current_row.contractor_name=item.contractor_name THEN CONTINUE; END IF;
            IF snapshot_date=current_row.valid_from THEN RAISE EXCEPTION 'Две разные версии в один день не поддерживаются'; END IF;
            UPDATE mart.dim_contractor SET valid_to=snapshot_date,is_current=false
            WHERE contractor_key=current_row.contractor_key;
        END IF;
        INSERT INTO mart.dim_contractor(contractor_id,contractor_name,valid_from,is_current)
        VALUES(item.contractor_id,item.contractor_name,snapshot_date,true);
        changed:=changed+1;
    END LOOP;
    RETURN changed;
END $$;
COMMIT;
