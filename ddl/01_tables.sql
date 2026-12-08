-- Создание рабочей схемы и таблиц в новой базе.
BEGIN;
CREATE SCHEMA drilling;
SET search_path TO drilling, public;
SET TIME ZONE 'Asia/Yekaterinburg';

-- Месторождения, на которых ведется бурение.
CREATE TABLE oil_fields (
    field_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    field_name text NOT NULL CHECK (btrim(field_name) <> ''),
    region text NOT NULL CHECK (btrim(region) <> '')
);
-- Номер куста уникален в пределах месторождения.
CREATE TABLE well_pads (
    pad_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    field_id integer NOT NULL,
    pad_number text NOT NULL CHECK (btrim(pad_number) <> ''),
    UNIQUE (field_id, pad_number),
    CONSTRAINT fk_well_pads_field FOREIGN KEY (field_id)
        REFERENCES oil_fields (field_id) ON DELETE RESTRICT
);
-- Подрядчики, которые выполняют бурение.
CREATE TABLE contractors (
    contractor_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    contractor_name text NOT NULL CHECK (btrim(contractor_name) <> '')
);
-- Буровые установки с уникальными инвентарными номерами.
CREATE TABLE drilling_rigs (
    rig_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rig_number text NOT NULL UNIQUE CHECK (btrim(rig_number) <> ''),
    model text NOT NULL CHECK (btrim(model) <> ''),
    -- Текущий статус установки рассчитывается в v_rig_status.
    status text NOT NULL DEFAULT 'Ожидание'
        CHECK (status IN ('Ожидание', 'Ремонт', 'Ликвидация'))
);
-- Скважины, плановые и фактические сроки, назначенные установка и подрядчик.
CREATE TABLE wells (
    well_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    well_number text NOT NULL CHECK (btrim(well_number) <> ''),
    pad_id integer NOT NULL,
    rig_id integer,
    contractor_id integer,
    target_depth numeric(10,2) NOT NULL CHECK (target_depth > 0 AND target_depth <> 'NaN'::numeric),
    planned_start_date date NOT NULL CHECK (isfinite(planned_start_date)),
    planned_end_date date NOT NULL CHECK (isfinite(planned_end_date)),
    actual_start_date date CHECK (isfinite(actual_start_date)),
    actual_end_date date CHECK (isfinite(actual_end_date)),
    status text NOT NULL DEFAULT 'Запланирована'
        CHECK (status IN ('Запланирована', 'Бурение', 'Завершена')),
    UNIQUE (pad_id, well_number),
    CHECK (planned_end_date >= planned_start_date),
    CHECK (actual_end_date >= actual_start_date),
    CONSTRAINT well_state_consistent CHECK (
        (status = 'Запланирована' AND actual_start_date IS NULL AND actual_end_date IS NULL)
        OR (status = 'Бурение' AND actual_start_date IS NOT NULL AND actual_end_date IS NULL
            AND rig_id IS NOT NULL AND contractor_id IS NOT NULL)
        OR (status = 'Завершена' AND actual_start_date IS NOT NULL AND actual_end_date IS NOT NULL
            AND rig_id IS NOT NULL AND contractor_id IS NOT NULL)
    ),
    CONSTRAINT fk_wells_pad FOREIGN KEY (pad_id)
        REFERENCES well_pads (pad_id) ON DELETE RESTRICT,
    CONSTRAINT fk_wells_rig FOREIGN KEY (rig_id)
        REFERENCES drilling_rigs (rig_id) ON DELETE RESTRICT,
    CONSTRAINT fk_wells_contractor FOREIGN KEY (contractor_id)
        REFERENCES contractors (contractor_id) ON DELETE RESTRICT
);
-- Один отчет о проходке на скважину за календарный день.
CREATE TABLE daily_reports (
    report_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    well_id integer NOT NULL,
    report_date date NOT NULL CHECK (isfinite(report_date)),
    drilled_meters numeric(10,2) NOT NULL
        CHECK (drilled_meters >= 0 AND drilled_meters <> 'NaN'::numeric),
    UNIQUE (well_id, report_date),
    CONSTRAINT fk_daily_reports_well FOREIGN KEY (well_id)
        REFERENCES wells (well_id) ON DELETE RESTRICT
);
-- Справочник причин, общих для всех событий простоя.
CREATE TABLE downtime_reasons (
    reason_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    reason_name text NOT NULL UNIQUE CHECK (btrim(reason_name) <> '')
);
-- Каждое событие простоя относится к одному суточному отчету.
CREATE TABLE downtime_events (
    downtime_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    report_id integer NOT NULL,
    reason_id integer NOT NULL,
    duration_minutes integer NOT NULL CHECK (duration_minutes BETWEEN 1 AND 1440),
    CONSTRAINT fk_downtime_events_report FOREIGN KEY (report_id)
        REFERENCES daily_reports (report_id) ON DELETE RESTRICT,
    CONSTRAINT fk_downtime_events_reason FOREIGN KEY (reason_id)
        REFERENCES downtime_reasons (reason_id) ON DELETE RESTRICT
);

-- Описания таблиц и столбцов, которые видны в свойствах объектов базы.
COMMENT ON SCHEMA drilling IS 'Учет бурения скважин';
COMMENT ON TABLE oil_fields IS 'Нефтяные месторождения';
COMMENT ON COLUMN oil_fields.field_id IS 'Идентификатор месторождения';
COMMENT ON COLUMN oil_fields.field_name IS 'Название месторождения';
COMMENT ON COLUMN oil_fields.region IS 'Регион расположения';
COMMENT ON TABLE well_pads IS 'Кусты скважин';
COMMENT ON COLUMN well_pads.pad_id IS 'Идентификатор куста';
COMMENT ON COLUMN well_pads.field_id IS 'Месторождение, которому принадлежит куст';
COMMENT ON COLUMN well_pads.pad_number IS 'Номер куста, уникальный внутри месторождения';
COMMENT ON TABLE contractors IS 'Подрядчики по бурению';
COMMENT ON COLUMN contractors.contractor_id IS 'Идентификатор подрядчика';
COMMENT ON COLUMN contractors.contractor_name IS 'Название подрядной организации';
COMMENT ON TABLE drilling_rigs IS 'Буровые установки компании';
COMMENT ON COLUMN drilling_rigs.rig_id IS 'Идентификатор установки';
COMMENT ON COLUMN drilling_rigs.rig_number IS 'Уникальный инвентарный номер установки';
COMMENT ON COLUMN drilling_rigs.model IS 'Модель установки';
COMMENT ON COLUMN drilling_rigs.status IS 'Статус, заданный вручную';
COMMENT ON TABLE wells IS 'Скважины, сроки и исполнители бурения';
COMMENT ON COLUMN wells.well_id IS 'Идентификатор скважины';
COMMENT ON COLUMN wells.well_number IS 'Номер скважины, уникальный внутри куста';
COMMENT ON COLUMN wells.pad_id IS 'Куст скважины';
COMMENT ON COLUMN wells.rig_id IS 'Установка, обязательная с начала бурения';
COMMENT ON COLUMN wells.contractor_id IS 'Подрядчик, обязательный с начала бурения';
COMMENT ON COLUMN wells.target_depth IS 'Проектная глубина в метрах, точность 0.01 м';
COMMENT ON COLUMN wells.planned_start_date IS 'Утвержденная дата начала бурения';
COMMENT ON COLUMN wells.planned_end_date IS 'Утвержденная дата окончания бурения';
COMMENT ON COLUMN wells.actual_start_date IS 'Фактический день начала, NULL до начала';
COMMENT ON COLUMN wells.actual_end_date IS 'Фактический день окончания, NULL до завершения';
COMMENT ON COLUMN wells.status IS 'Запланирована/Бурение/Завершена';
COMMENT ON TABLE daily_reports IS 'Один отчет на скважину за календарный день, включая нулевую проходку';
COMMENT ON COLUMN daily_reports.report_id IS 'Идентификатор отчета';
COMMENT ON COLUMN daily_reports.well_id IS 'Скважина, к которой относится отчет';
COMMENT ON COLUMN daily_reports.report_date IS 'Дата суточного отчета';
COMMENT ON COLUMN daily_reports.drilled_meters IS 'Фактическая суточная проходка в метрах, точность 0.01 м';
COMMENT ON TABLE downtime_reasons IS 'Справочник причин простоя';
COMMENT ON COLUMN downtime_reasons.reason_id IS 'Идентификатор причины';
COMMENT ON COLUMN downtime_reasons.reason_name IS 'Уникальное название причины простоя';
COMMENT ON TABLE downtime_events IS 'События простоя, привязанные к отчету';
COMMENT ON COLUMN downtime_events.downtime_id IS 'Идентификатор события';
COMMENT ON COLUMN downtime_events.report_id IS 'Суточный отчет, к которому относится простой';
COMMENT ON COLUMN downtime_events.reason_id IS 'Причина простоя';
COMMENT ON COLUMN downtime_events.duration_minutes IS 'Длительность простоя в минутах. Всего за сутки до 1440 минут';
COMMIT;
