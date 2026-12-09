--Approved hours by quarter and event
SELECT year_quarter, event_name, seats_filled, attended_hours, approved_hours
FROM rpt_hours_by_quarter_event
ORDER BY year_quarter, approved_hours DESC;

-- Approved hours by quarter and shift role, with each role's share of its quarter
SELECT year_quarter, shift_role, approved_hours,
       ROUND(100.0 * approved_hours / NULLIF(SUM(approved_hours) OVER (PARTITION BY year_quarter), 0), 1) AS pct_of_quarter
FROM rpt_hours_by_quarter_role
ORDER BY year_quarter, approved_hours DESC;

-- Quarter-over-quarter change in approved hours
WITH q AS (
    SELECT year_quarter, SUM(approved_hours) AS approved_hours
    FROM rpt_hours_by_quarter_event
    GROUP BY year_quarter
)
SELECT year_quarter, approved_hours,
       approved_hours - LAG(approved_hours) OVER (ORDER BY year_quarter) AS change_vs_prior_quarter
FROM q
ORDER BY year_quarter;

-- Coordinator workload by quarter
SELECT year_quarter, coordinator_name, events, seats_filled, approved_hours
FROM rpt_coordinator_workload
ORDER BY year_quarter, approved_hours DESC;

-- Top volunteers by approved hours
SELECT volunteer_name, approved_assignments, approved_hours, last_approved_at
FROM rpt_volunteer_summary
ORDER BY approved_hours DESC, volunteer_name
LIMIT 10;