-- Проверки при записи скважин, отчетов и простоев.
BEGIN;
SET search_path TO drilling, public;

-- Проверяет даты скважины, назначение установки и подрядчика, график бурения.
CREATE FUNCTION guard_well() RETURNS trigger
LANGUAGE plpgsql SET search_path = drilling, pg_temp AS $$
DECLARE other_well integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.actual_start_date IS NOT NULL THEN
            RAISE EXCEPTION 'Историческую скважину после начала бурения удалять нельзя' USING ERRCODE = '23514';
        END IF;
        RETURN OLD;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF (NEW.planned_start_date, NEW.planned_end_date)
            IS DISTINCT FROM (OLD.planned_start_date, OLD.planned_end_date) THEN
            RAISE EXCEPTION 'Утвержденные плановые даты неизменны' USING ERRCODE = '23514';
        END IF;
        IF OLD.actual_start_date IS NOT NULL AND
           (NEW.rig_id, NEW.contractor_id) IS DISTINCT FROM (OLD.rig_id, OLD.contractor_id) THEN
            RAISE EXCEPTION 'Установка и подрядчик после начала бурения не заменяются' USING ERRCODE = '23514';
        END IF;
        IF (OLD.status = 'Завершена' AND NEW.status <> 'Завершена') OR
           (OLD.actual_start_date IS NOT NULL AND NEW.actual_start_date IS NULL) THEN
            RAISE EXCEPTION 'Нельзя отменить состоявшееся начало или завершение' USING ERRCODE = '23514';
        END IF;
        -- Пропускаем повторную проверку, если значения строки не изменились.
        IF NEW IS NOT DISTINCT FROM OLD THEN RETURN NEW; END IF;
    END IF;
    IF NEW.actual_start_date IS NOT NULL AND NEW.status = 'Запланирована' THEN
        NEW.status := 'Бурение';
    END IF;
    IF NEW.actual_start_date > CURRENT_DATE OR NEW.actual_end_date > CURRENT_DATE THEN
        RAISE EXCEPTION 'Фактическая дата не может быть в будущем' USING ERRCODE = '23514';
    END IF;
    -- Блокировка установки позволяет проверять ее расписание по очереди.
    IF NEW.rig_id IS NOT NULL THEN
        UPDATE drilling_rigs SET status = status WHERE rig_id = NEW.rig_id;
        IF NEW.status = 'Бурение' AND EXISTS (
            SELECT 1 FROM drilling_rigs WHERE rig_id = NEW.rig_id AND status IN ('Ремонт', 'Ликвидация')
        ) AND (TG_OP = 'INSERT' OR NEW.actual_start_date IS DISTINCT FROM OLD.actual_start_date) THEN
            RAISE EXCEPTION 'Недоступная установка не может начать бурение' USING ERRCODE = '23514';
        END IF;
        IF NEW.status = 'Запланирована' AND EXISTS (
            SELECT 1 FROM drilling_rigs WHERE rig_id = NEW.rig_id AND status = 'Ликвидация'
        ) THEN
            RAISE EXCEPTION 'Нельзя назначить ликвидируемую установку' USING ERRCODE = '23514';
        END IF;
        IF TG_OP = 'INSERT' OR NEW.rig_id IS DISTINCT FROM OLD.rig_id THEN
            SELECT w.well_id INTO other_well FROM wells w
            WHERE w.rig_id = NEW.rig_id AND w.well_id <> NEW.well_id
              AND daterange(NEW.planned_start_date, NEW.planned_end_date + 6, '[)') &&
                  daterange(COALESCE(w.actual_start_date, w.planned_start_date),
                            COALESCE(w.actual_end_date, w.planned_end_date) + 6, '[)')
            LIMIT 1;
            IF FOUND THEN
                RAISE EXCEPTION 'График установки конфликтует со скважиной %', other_well USING ERRCODE = '23514';
            END IF;
        END IF;
        IF NEW.actual_start_date IS NOT NULL THEN
            SELECT w.well_id INTO other_well FROM wells w
            WHERE w.rig_id = NEW.rig_id AND w.well_id <> NEW.well_id
              AND w.actual_start_date IS NOT NULL
              AND daterange(NEW.actual_start_date, NEW.actual_end_date + 6, '[)') &&
                  daterange(w.actual_start_date, w.actual_end_date + 6, '[)')
            LIMIT 1;
            IF FOUND THEN
                RAISE EXCEPTION 'Фактическое бурение или подготовка конфликтует со скважиной %', other_well USING ERRCODE = '23514';
            END IF;
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM daily_reports r WHERE r.well_id = NEW.well_id AND
        (NEW.actual_start_date IS NULL OR r.report_date < NEW.actual_start_date
         OR r.report_date > COALESCE(NEW.actual_end_date, CURRENT_DATE))) THEN
        RAISE EXCEPTION 'Новые даты скважины исключают существующие отчеты' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER wells_guard BEFORE INSERT OR UPDATE OR DELETE ON wells
FOR EACH ROW EXECUTE FUNCTION guard_well();

-- Проверяет, что отчет относится к скважине и попадает в фактические даты бурения.
CREATE FUNCTION guard_report() RETURNS trigger
LANGUAGE plpgsql SET search_path = drilling, pg_temp AS $$
DECLARE w wells%ROWTYPE;
BEGIN
    IF TG_OP = 'UPDATE' AND (NEW.well_id, NEW.report_date) IS DISTINCT FROM (OLD.well_id, OLD.report_date) THEN
        RAISE EXCEPTION 'Привязку и дату отчета не меняют; исправляется значение проходки' USING ERRCODE = '23514';
    END IF;
    UPDATE wells SET well_number = well_number WHERE well_id = NEW.well_id RETURNING * INTO w;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Скважина не найдена' USING ERRCODE = '23503';
    END IF;
    IF TG_OP = 'INSERT' AND w.status <> 'Бурение' THEN
        RAISE EXCEPTION 'Новые отчеты вносятся только во время бурения' USING ERRCODE = '23514';
    END IF;
    IF w.actual_start_date IS NULL OR NEW.report_date < w.actual_start_date
       OR NEW.report_date > COALESCE(w.actual_end_date, CURRENT_DATE) OR NEW.report_date > CURRENT_DATE THEN
        RAISE EXCEPTION 'Дата отчета вне фактического периода бурения' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER reports_guard BEFORE INSERT OR UPDATE ON daily_reports
FOR EACH ROW EXECUTE FUNCTION guard_report();

-- Проверяет, что сумма простоев по одному отчету не превышает 1440 минут.
CREATE FUNCTION guard_downtime() RETURNS trigger
LANGUAGE plpgsql SET search_path = drilling, pg_temp AS $$
DECLARE total_minutes bigint;
BEGIN
    -- Блокируем отчет, чтобы одновременно по нему считалась только одна сумма простоев.
    UPDATE daily_reports SET drilled_meters = drilled_meters WHERE report_id = NEW.report_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Отчет не найден' USING ERRCODE = '23503'; END IF;
    SELECT COALESCE(sum(duration_minutes), 0) INTO total_minutes FROM downtime_events
    WHERE report_id = NEW.report_id AND downtime_id <> NEW.downtime_id;
    IF total_minutes + NEW.duration_minutes > 1440 THEN
        RAISE EXCEPTION 'Сумма простоев по отчету превышает 1440 минут' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER downtime_guard BEFORE INSERT OR UPDATE ON downtime_events
FOR EACH ROW EXECUTE FUNCTION guard_downtime();

-- Считает процент. Возвращает NULL, если данных нет или знаменатель равен нулю.
CREATE FUNCTION safe_percent(part numeric, whole numeric) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF part IS NULL OR whole IS NULL OR whole = 0 THEN RETURN NULL; END IF;
    RETURN round(100 * part / whole, 2);
END $$;
COMMENT ON FUNCTION safe_percent(numeric, numeric) IS 'Доля в процентах. Результат NULL, если не хватает данных или знаменатель равен нулю';
COMMIT;
