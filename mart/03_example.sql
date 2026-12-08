-- Квартальный отчет о проходке и простоях по подрядчикам.
SELECT d.calendar_year,d.calendar_quarter,c.contractor_id,c.contractor_name,
    sum(f.drilled_meters) AS drilled_meters,sum(f.downtime_minutes) AS downtime_minutes
FROM mart.fact_daily_drilling f JOIN mart.dim_date d USING(date_key)
JOIN mart.dim_contractor c USING(contractor_key)
GROUP BY d.calendar_year,d.calendar_quarter,c.contractor_id,c.contractor_name
ORDER BY d.calendar_year,d.calendar_quarter,c.contractor_id,c.contractor_name;
