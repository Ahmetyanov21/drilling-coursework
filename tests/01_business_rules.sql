-- Запуск после ddl/01..03. Тестовые записи откатываются.
\set ON_ERROR_STOP on
BEGIN;
SET search_path TO drilling, public;
SET TIME ZONE 'Asia/Yekaterinburg';
-- Останавливает тест, если условие не выполнено.
CREATE FUNCTION pg_temp.assert_true(ok boolean, message text) RETURNS void
LANGUAGE plpgsql AS $$ BEGIN
    IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', message; END IF;
END $$;
-- Выполняет ошибочную операцию и проверяет код ошибки.
CREATE FUNCTION pg_temp.expect_error(statement text, expected_state text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE caught boolean := false;
BEGIN
    BEGIN EXECUTE statement;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE <> expected_state THEN RAISE; END IF;
        caught := true;
    END;
    IF NOT caught THEN RAISE EXCEPTION 'Ожидаемая ошибка % не возникла: %', expected_state, statement; END IF;
END $$;

-- Проверяем правила на тестовых скважинах, отчетах и событиях простоя.
DO $$
DECLARE f integer; p integer; c integer; c_empty integer; rig integer; rig2 integer;
        w integer; w2 integer; w3 integer; w4 integer; r integer; r2 integer; reason integer; event_id integer;
BEGIN
    INSERT INTO oil_fields(field_name, region) VALUES ('Тест', 'Тест') RETURNING field_id INTO f;
    INSERT INTO well_pads(field_id, pad_number) VALUES (f, 'Тест') RETURNING pad_id INTO p;
    INSERT INTO contractors(contractor_name) VALUES ('Тест') RETURNING contractor_id INTO c;
    INSERT INTO contractors(contractor_name) VALUES ('Тест без скважин') RETURNING contractor_id INTO c_empty;
    INSERT INTO drilling_rigs(rig_number, model) VALUES ('TEST-RIG-A', 'Тест') RETURNING rig_id INTO rig;
    INSERT INTO drilling_rigs(rig_number, model) VALUES ('TEST-RIG-B', 'Тест') RETURNING rig_id INTO rig2;
    INSERT INTO downtime_reasons(reason_name) VALUES ('TEST-REASON') RETURNING reason_id INTO reason;
    PERFORM pg_temp.assert_true((SELECT completed_well_count = 0 FROM v_contractor_statistics WHERE contractor_id=c_empty), 'Подрядчик без скважин: 0');
    PERFORM pg_temp.assert_true(safe_percent(NULL, 10) IS NULL AND safe_percent(1, NULL) IS NULL
        AND safe_percent(1, 0) IS NULL AND safe_percent(1, 4) = 25, 'NULL и нулевой знаменатель');

    INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date,actual_start_date)
    VALUES ('TEST-1',p,rig,c,300,CURRENT_DATE-60,CURRENT_DATE-50,CURRENT_DATE-60) RETURNING well_id INTO w;
    PERFORM pg_temp.assert_true((SELECT status='Бурение' FROM wells WHERE well_id=w), 'Автоматическое начало');
    PERFORM pg_temp.assert_true((SELECT current_depth=0 FROM v_well_progress WHERE well_id=w), 'Глубина без отчетов: 0');
    PERFORM pg_temp.assert_true((SELECT status='В работе' FROM v_rig_status WHERE rig_id=rig), 'Автоматическое состояние установки');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET planned_end_date=planned_end_date+1 WHERE well_id=%s',w),'23514');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET contractor_id=%s WHERE well_id=%s',c_empty,w),'23514');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET status=''Завершена'' WHERE well_id=%s',w),'23514');
    PERFORM pg_temp.expect_error(format('DELETE FROM wells WHERE well_id=%s',w),'23514');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-61,10)',w),'23514');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE+1,10)',w),'23514');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-60,-1)',w),'23514');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-60,''NaN'')',w),'23514');
    INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(w,CURRENT_DATE-60,0) RETURNING report_id INTO r;
    INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(w,CURRENT_DATE-59,450) RETURNING report_id INTO r2;
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-60,1)',w),'23505');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-58,NULL)',w),'23502');
    INSERT INTO downtime_events(report_id,reason_id,duration_minutes) VALUES(r,reason,1000) RETURNING downtime_id INTO event_id;
    INSERT INTO downtime_events(report_id,reason_id,duration_minutes) VALUES(r,reason,440);
    PERFORM pg_temp.expect_error(format('INSERT INTO downtime_events(report_id,reason_id,duration_minutes) VALUES(%s,%s,1)',r,reason),'23514');
    PERFORM pg_temp.expect_error(format('UPDATE downtime_events SET duration_minutes=1001 WHERE downtime_id=%s',event_id),'23514');
    PERFORM pg_temp.expect_error(format('INSERT INTO downtime_events(report_id,reason_id,duration_minutes) VALUES(%s,%s,0)',r2,reason),'23514');
    INSERT INTO downtime_events(report_id,reason_id,duration_minutes) VALUES(r2,reason,1100);
    PERFORM pg_temp.expect_error(format('UPDATE downtime_events SET report_id=%s WHERE downtime_id=%s',r2,event_id),'23514');
    UPDATE wells SET status='Завершена',actual_end_date=CURRENT_DATE-50 WHERE well_id=w;
    PERFORM pg_temp.assert_true((SELECT completed_well_count=1 FROM v_contractor_statistics WHERE contractor_id=c), 'Счетчик завершений: 1');
    PERFORM pg_temp.assert_true((SELECT current_depth=450 AND remaining_meters=-150 FROM v_well_progress WHERE well_id=w), 'Перебуривание не теряется');
    PERFORM pg_temp.expect_error(format('INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(%s,CURRENT_DATE-58,0)',w),'23514');
    UPDATE daily_reports SET drilled_meters=449 WHERE report_id=r2;
    PERFORM pg_temp.assert_true((SELECT current_depth=449 FROM v_well_progress WHERE well_id=w), 'Исправление уже существующего отчета отражается в глубине');

    INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date)
    VALUES ('TEST-2',p,rig,c,300,CURRENT_DATE-44,CURRENT_DATE-40) RETURNING well_id INTO w2;
    PERFORM pg_temp.expect_error(format('UPDATE wells SET actual_start_date=CURRENT_DATE-45 WHERE well_id=%s',w2),'23514');
    UPDATE wells SET actual_start_date=CURRENT_DATE-44 WHERE well_id=w2;
    INSERT INTO daily_reports(well_id,report_date,drilled_meters) VALUES(w2,CURRENT_DATE-44,0);
    UPDATE wells SET status='Завершена', actual_end_date=CURRENT_DATE-40 WHERE well_id=w2;
    PERFORM pg_temp.assert_true((SELECT completed_well_count=2 FROM v_contractor_statistics WHERE contractor_id=c), 'Завершение до проектной глубины учитывается');
    PERFORM pg_temp.assert_true((SELECT count(*)=4 FROM v_missing_reports WHERE well_id=w2), 'Пропуски отличимы от отчета с 0 метров');
    -- План с четырьмя полными днями подготовки отклоняется.
    PERFORM pg_temp.expect_error(format(
        'INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date)
         VALUES (''TEST-CONFLICT'',%s,%s,%s,300,CURRENT_DATE-35,CURRENT_DATE-20)',p,rig,c),'23514');
    INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date)
    VALUES ('TEST-3',p,rig,c,300,CURRENT_DATE-34,CURRENT_DATE-20) RETURNING well_id INTO w3;
    UPDATE wells SET actual_end_date=CURRENT_DATE-35 WHERE well_id=w2;
    PERFORM pg_temp.assert_true((SELECT actual_end_date=CURRENT_DATE-35 FROM wells WHERE well_id=w2), 'Фактическая задержка сохраняется');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET actual_start_date=CURRENT_DATE-34 WHERE well_id=%s',w3),'23514');
    UPDATE drilling_rigs SET status='Ремонт' WHERE rig_id=rig;
    PERFORM pg_temp.expect_error(format('UPDATE wells SET actual_start_date=CURRENT_DATE-29 WHERE well_id=%s',w3),'23514');
    UPDATE drilling_rigs SET status='Ожидание' WHERE rig_id=rig;
    UPDATE wells SET actual_start_date=CURRENT_DATE-29 WHERE well_id=w3;
    PERFORM pg_temp.assert_true((SELECT completed_well_count=2 FROM v_contractor_statistics WHERE contractor_id=c), 'Текущее бурение не увеличивает счетчик');

    INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date,actual_start_date)
    VALUES ('TEST-4',p,rig2,c,100,CURRENT_DATE-10,CURRENT_DATE-3,CURRENT_DATE-10) RETURNING well_id INTO w4;
    UPDATE wells SET status='Завершена',actual_end_date=CURRENT_DATE-3 WHERE well_id=w4;
    PERFORM pg_temp.assert_true((SELECT status='Подготовка' FROM v_rig_status WHERE rig_id=rig2), 'Пять дней подготовки');
    UPDATE drilling_rigs SET status='Ремонт' WHERE rig_id=rig2;
    PERFORM pg_temp.assert_true((SELECT status='Ремонт' FROM v_rig_status WHERE rig_id=rig2), 'Ремонт имеет приоритет');
    UPDATE drilling_rigs SET status='Ожидание' WHERE rig_id=rig2;
    UPDATE wells SET actual_end_date=CURRENT_DATE WHERE well_id=w4;
    PERFORM pg_temp.assert_true((SELECT status='Подготовка' FROM v_rig_status WHERE rig_id=rig2), 'Сразу после завершения установка уже в подготовке');
    UPDATE wells SET actual_end_date=CURRENT_DATE-5 WHERE well_id=w4;
    PERFORM pg_temp.assert_true((SELECT status='Подготовка' FROM v_rig_status WHERE rig_id=rig2), 'Пятый полный день еще относится к подготовке');
    UPDATE wells SET actual_end_date=CURRENT_DATE-6 WHERE well_id=w4;
    PERFORM pg_temp.assert_true((SELECT status='Ожидание' FROM v_rig_status WHERE rig_id=rig2), 'После подготовки установка ожидает');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET status=''Запланирована'', actual_start_date=NULL, actual_end_date=NULL WHERE well_id=%s',w4),'23514');
    PERFORM pg_temp.expect_error(format('UPDATE wells SET actual_start_date=CURRENT_DATE+1 WHERE well_id=%s',w4),'23514');
    PERFORM pg_temp.expect_error(format('UPDATE daily_reports SET report_date=report_date+1 WHERE report_id=%s',r2),'23514');
    RAISE NOTICE 'PASS: бизнес-ограничения, расчетные показатели и граничные случаи';
END $$;
ROLLBACK;
