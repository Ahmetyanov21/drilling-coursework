-- Заполнение пустых таблиц учебными данными.
-- Даты отсчитываются от дня запуска.
BEGIN;
SET search_path TO drilling, public;
SET TIME ZONE 'Asia/Yekaterinburg';

-- Проходка распределяется по дням с учетом заданных весов.
-- Округляем накопленную проходку, чтобы сохранить общий метраж.
CREATE FUNCTION pg_temp.distribute_drilled_meters(weights integer[], total_meters numeric)
RETURNS numeric[] LANGUAGE sql IMMUTABLE AS $$
    WITH daily_weights AS (
        SELECT day, weight,
               sum(weight) OVER (ORDER BY day) AS cumulative_weight,
               sum(weight) OVER () AS total_weight
        FROM unnest(weights) WITH ORDINALITY AS days(weight, day)
    )
    SELECT array_agg(
        round(total_meters * cumulative_weight / total_weight, 2)
        - round(total_meters * (cumulative_weight - weight) / total_weight, 2)
        ORDER BY day
    )
    FROM daily_weights;
$$;

-- Создаем справочники, скважины, суточные отчеты и события простоя.
DO $$
DECLARE f integer; p integer; w integer; report integer; k integer; cycle integer; day_no integer;
        length_days integer; planned_depth numeric; completed_depth numeric;
        daily_weights integer[]; daily_meters numeric[]; d date; finish date; planned_finish date;
        rigs integer[] := '{}'; pads integer[] := '{}'; companies integer[] := '{}'; reasons integer[] := '{}';
        names text[] := ARRAY['Учебное Северное','Учебное Центральное','Учебное Южное'];
BEGIN
    IF EXISTS (SELECT 1 FROM oil_fields) OR EXISTS (SELECT 1 FROM drilling_rigs)
        OR EXISTS (SELECT 1 FROM contractors) OR EXISTS (SELECT 1 FROM downtime_reasons) THEN
        RAISE EXCEPTION 'Демонстрационные данные загружаются только в пустую схему';
    END IF;
    FOR k IN 1..3 LOOP
        INSERT INTO oil_fields(field_name,region) VALUES(names[k], 'Условный регион '||k) RETURNING field_id INTO f;
        FOR cycle IN 1..3 LOOP
            INSERT INTO well_pads(field_id,pad_number) VALUES(f, cycle::text) RETURNING pad_id INTO p;
            pads := array_append(pads,p);
        END LOOP;
    END LOOP;
    FOR k IN 1..5 LOOP
        INSERT INTO contractors(contractor_name)
        VALUES (CASE WHEN k = 1 THEN 'БурСервис' ELSE 'Учебный подрядчик ' || k END)
        RETURNING contractor_id INTO f;
        companies := array_append(companies,f);
    END LOOP;
    FOR k IN 1..6 LOOP
        INSERT INTO downtime_reasons(reason_name) VALUES ((ARRAY[
            'Неисправность оборудования','Ожидание материалов','Погодные условия',
            'Отключение электроснабжения','Ожидание согласования','Неплановое обслуживание'])[k])
        RETURNING reason_id INTO f;
        reasons := array_append(reasons,f);
    END LOOP;
    FOR k IN 1..12 LOOP
        INSERT INTO drilling_rigs(rig_number,model)
        VALUES('БУ-'||lpad(k::text,2,'0'), 'Учебная модель '||((k-1)%3+1)) RETURNING rig_id INTO f;
        rigs := array_append(rigs,f);
    END LOOP;
    FOR k IN 1..12 LOOP
        FOR cycle IN 0..11 LOOP
            d := CURRENT_DATE-1000 + cycle*65 + (k%4)*2;
            length_days := 25 + (k*7+cycle*11)%20;
            finish := d + length_days-1;
            planned_finish := finish + CASE WHEN (k*5+cycle*3)%11<3 THEN -3 ELSE 2 END;
            planned_depth := length_days * 80;
            -- Фактическая глубина некоторых скважин отличается от проектной.
            completed_depth := planned_depth * CASE (k+cycle)%12
                WHEN 0 THEN 1.02 WHEN 1 THEN 0.97 ELSE 1.00 END;
            daily_weights := ARRAY(
                SELECT CASE WHEN (day+k+cycle)%13=0 THEN 0
                            ELSE 55+(day*13+k*17+cycle*7)%100 END
                FROM generate_series(0, length_days-1) AS days(day)
                ORDER BY day
            );
            daily_meters := pg_temp.distribute_drilled_meters(daily_weights, completed_depth);
            INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,
                planned_start_date,planned_end_date,actual_start_date)
            VALUES('У-'||k||'-'||cycle,pads[(k+cycle)%9+1],rigs[k],companies[(k+cycle)%4+1],
                planned_depth,d,planned_finish,d) RETURNING well_id INTO w;
            FOR day_no IN 0..length_days-1 LOOP
                INSERT INTO daily_reports(well_id,report_date,drilled_meters)
                VALUES(w,d+day_no,daily_meters[day_no+1]) RETURNING report_id INTO report;
                IF (day_no+k+cycle)%3=0 THEN
                    INSERT INTO downtime_events(report_id,reason_id,duration_minutes)
                    VALUES(report,reasons[(day_no+k)%6+1],30+(day_no*19+k*31)%480);
                END IF;
                IF (day_no+k+cycle)%17=0 THEN
                    INSERT INTO downtime_events(report_id,reason_id,duration_minutes)
                    VALUES(report,reasons[1],120);
                END IF;
            END LOOP;
            UPDATE wells SET status='Завершена',actual_end_date=finish WHERE well_id=w;
        END LOOP;
    END LOOP;
    -- Шесть скважин в бурении и две установки на подготовке.
    FOR k IN 1..8 LOOP
        d := CURRENT_DATE-12;
        finish := CASE WHEN k<=6 THEN CURRENT_DATE ELSE CURRENT_DATE-(k-5) END;
        length_days := finish-d+1;
        planned_depth := CASE WHEN k<=6 THEN 3200 ELSE length_days*90 END;
        daily_weights := ARRAY(
            SELECT CASE WHEN day%7=0 THEN 0 ELSE 75+day*3 END
            FROM generate_series(0, length_days-1) AS days(day)
            ORDER BY day
        );
        daily_meters := CASE WHEN k<=6 THEN daily_weights::numeric[]
                            ELSE pg_temp.distribute_drilled_meters(daily_weights, planned_depth) END;
        INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,
            planned_start_date,planned_end_date,actual_start_date)
        VALUES('ТЕК-'||k,pads[k],rigs[k],companies[(k-1)%4+1],planned_depth,d,
            CASE WHEN k=1 THEN CURRENT_DATE-2 ELSE CURRENT_DATE+15 END,d) RETURNING well_id INTO w;
        FOR day_no IN 0..(finish-d) LOOP
            -- Оставляем один день без отчета для проверки v_missing_reports.
            IF k=1 AND d+day_no=CURRENT_DATE-2 THEN CONTINUE; END IF;
            INSERT INTO daily_reports(well_id,report_date,drilled_meters)
            VALUES(w,d+day_no,daily_meters[day_no+1]) RETURNING report_id INTO report;
            IF day_no%3=0 THEN
                INSERT INTO downtime_events(report_id,reason_id,duration_minutes)
                VALUES(report,reasons[k%6+1],45+k*15);
            END IF;
        END LOOP;
        IF k>6 THEN UPDATE wells SET status='Завершена',actual_end_date=finish WHERE well_id=w; END IF;
    END LOOP;
    FOR k IN 11..12 LOOP
        INSERT INTO wells(well_number,pad_id,rig_id,contractor_id,target_depth,planned_start_date,planned_end_date)
        VALUES('ПЛАН-'||k,pads[k%9+1],rigs[k],companies[k%4+1],3500,CURRENT_DATE+10,CURRENT_DATE+40);
    END LOOP;
    UPDATE drilling_rigs SET status='Ремонт' WHERE rig_id=rigs[9];
    UPDATE drilling_rigs SET status='Ликвидация' WHERE rig_id=rigs[10];
END $$;
DROP FUNCTION pg_temp.distribute_drilled_meters(integer[], numeric);
ANALYZE;
COMMIT;
