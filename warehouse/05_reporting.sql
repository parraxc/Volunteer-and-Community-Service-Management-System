CREATE OR REPLACE TABLE rpt_hours_by_quarter_event AS
SELECT d.year_quarter,
       e.event_id,
       e.event_name,
       COUNT(*) FILTER (WHERE f.holds_seat)  AS seats_filled,
       COUNT(f.attended_hours)               AS attended_assignments,
       COALESCE(SUM(f.attended_hours), 0)    AS attended_hours,
       COUNT(f.approved_hours)               AS approved_assignments,
       COALESCE(SUM(f.approved_hours), 0)    AS approved_hours
FROM wh.fact_assignment f
JOIN wh.dim_date  d ON d.date_key = f.date_key
JOIN wh.dim_event e ON e.event_id = f.event_id
GROUP BY d.year_quarter, e.event_id, e.event_name;

CREATE OR REPLACE TABLE rpt_hours_by_quarter_role AS
SELECT d.year_quarter,
       s.shift_role_code,
       s.shift_role,
       COUNT(*) FILTER (WHERE f.holds_seat)  AS seats_filled,
       COALESCE(SUM(f.attended_hours), 0)    AS attended_hours,
       COALESCE(SUM(f.approved_hours), 0)    AS approved_hours
FROM wh.fact_assignment f
JOIN wh.dim_date  d ON d.date_key = f.date_key
JOIN wh.dim_shift s ON s.shift_id = f.shift_id
GROUP BY d.year_quarter, s.shift_role_code, s.shift_role;

CREATE OR REPLACE TABLE rpt_coordinator_workload AS
SELECT d.year_quarter,
       e.coordinator_id,
       e.coordinator_name,
       COUNT(DISTINCT e.event_id)            AS events,
       COUNT(*) FILTER (WHERE f.holds_seat)  AS seats_filled,
       COALESCE(SUM(f.approved_hours), 0)    AS approved_hours
FROM wh.fact_assignment f
JOIN wh.dim_date  d ON d.date_key = f.date_key
JOIN wh.dim_event e ON e.event_id = f.event_id
GROUP BY d.year_quarter, e.coordinator_id, e.coordinator_name;

CREATE OR REPLACE TABLE rpt_volunteer_summary AS
SELECT v.volunteer_id,
       v.volunteer_name,
       v.background_check,
       COUNT(*) FILTER (WHERE f.holds_seat)  AS seats_held,
       COUNT(f.approved_hours)               AS approved_assignments,
       COALESCE(SUM(f.approved_hours), 0)    AS approved_hours,
       MAX(f.approved_at)                    AS last_approved_at
FROM wh.dim_volunteer v
LEFT JOIN wh.fact_assignment f ON f.volunteer_id = v.volunteer_id
GROUP BY v.volunteer_id, v.volunteer_name, v.background_check;

SELECT 'rpt_hours_by_quarter_event' AS tbl, COUNT(*) AS n FROM rpt_hours_by_quarter_event
UNION ALL SELECT 'rpt_hours_by_quarter_role', COUNT(*) FROM rpt_hours_by_quarter_role
UNION ALL SELECT 'rpt_coordinator_workload', COUNT(*) FROM rpt_coordinator_workload
UNION ALL SELECT 'rpt_volunteer_summary', COUNT(*) FROM rpt_volunteer_summary;