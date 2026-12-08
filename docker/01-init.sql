\set ON_ERROR_STOP on

-- Создаем рабочую схему и заполняем ее данными.
\i /coursework/ddl/01_tables.sql
\i /coursework/ddl/02_rules.sql
\i /coursework/ddl/03_views.sql
\i /coursework/data/01_sample_data.sql
-- Сравниваем планы до установки постоянных индексов.
\i /coursework/tests/03_index_experiments.sql
\i /coursework/ddl/04_indexes.sql
-- Создаем и заполняем аналитическую витрину.
\i /coursework/mart/01_schema.sql
\i /coursework/mart/02_demo_load.sql
-- Проверяем бизнес-правила, рабочие данные и витрину.
\i /coursework/tests/01_business_rules.sql
\i /coursework/tests/02_data_integrity.sql
\i /coursework/tests/05_mart.sql
