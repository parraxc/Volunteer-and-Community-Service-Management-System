-- 1. dimensions are small: refresh them fully (upsert)
INSERT OR REPLACE INTO dim_volunteer
SELECT VolunteerID, VolunteerName, CAST(BackgroundCheck AS BOOLEAN)
FROM ods.Volunteer;

INSERT OR REPLACE INTO dim_event
SELECT e.EventID, e.EventName, e.EventDate, e.CoordinatorID, sm.StaffName
FROM ods.Event e
JOIN ods.StaffMember sm ON sm.StaffID = e.CoordinatorID;

INSERT OR REPLACE INTO dim_shift
SELECT sd.ShiftID, sd.EventID, sd.ShiftRole, sd.ShiftRoleDescription, sd.Capacity,
       sd.StartDateTime, sd.EndDateTime,
       ROUND(date_diff('second', sd.StartDateTime, sd.EndDateTime) / 3600.0, 2)
FROM ods.v_ShiftDecoded sd;

-- 2. the batch: anything approved since the watermark (with a 5-minute overlap
--    for late commits), new assignments, and changed unapproved attendance.
--    The comparison sweep also catches cancellations and changed event/date mappings.
CREATE TEMP TABLE batch AS
SELECT vs.VolunteerID AS volunteer_id, vs.ShiftID AS shift_id, s.EventID AS event_id,
       CAST(strftime(e.EventDate, '%Y%m%d') AS INTEGER) AS date_key,
       vs.StatusName AS status,
       CAST(st.HoldSeat AS BOOLEAN) AS holds_seat,
       vs.CheckInTime AS check_in, vs.CheckOutTime AS check_out,
       CASE WHEN vs.CheckOutTime IS NOT NULL
            THEN ROUND(date_diff('second', vs.CheckInTime, vs.CheckOutTime) / 3600.0, 2)
       END AS attended_hours,
       vh.HoursWorked AS approved_hours,
       vs.ApprovedAt AS approved_at,
       CAST(now() AS TIMESTAMP) AS loaded_at
FROM ods.VolunteerShift vs
JOIN ods.Shift s              ON s.ShiftID = vs.ShiftID
JOIN ods.Event e              ON e.EventID = s.EventID
JOIN ods.AssignmentStatus st  ON st.StatusName = vs.StatusName
LEFT JOIN ods.VolunteerHours vh
       ON vh.VolunteerID = vs.VolunteerID AND vh.ShiftID = vs.ShiftID
WHERE vs.ApprovedAt > (SELECT last_value FROM load_watermark
                       WHERE source_name = 'approved_hours') - INTERVAL 5 MINUTE
   OR EXISTS (SELECT 1 FROM fact_assignment f
               WHERE f.volunteer_id=vs.VolunteerID AND f.shift_id=vs.ShiftID
               AND (f.status IS DISTINCT FROM vs.StatusName
                 OR f.holds_seat IS DISTINCT FROM CAST(st.HoldSeat AS BOOLEAN)
                 OR f.check_in IS DISTINCT FROM vs.CheckInTime
                 OR f.check_out IS DISTINCT FROM vs.CheckOutTime
                 OR f.approved_hours IS DISTINCT FROM vh.HoursWorked
                 OR f.approved_at IS DISTINCT FROM vs.ApprovedAt
                 OR f.event_id IS DISTINCT FROM s.EventID
                 OR f.date_key IS DISTINCT FROM CAST(strftime(e.EventDate, '%Y%m%d') AS INTEGER)))
   OR NOT EXISTS (SELECT 1 FROM fact_assignment f
                  WHERE f.volunteer_id = vs.VolunteerID AND f.shift_id = vs.ShiftID);

-- Upsert is idempotent: loading a row twice changes nothing
INSERT OR REPLACE INTO fact_assignment SELECT * FROM batch;

-- 4. move the watermark forward, never backward
UPDATE load_watermark
SET last_value  = GREATEST(last_value, COALESCE((SELECT MAX(approved_at) FROM batch), last_value)),
    last_run    = CAST(now() AS TIMESTAMP),
    rows_loaded = (SELECT COUNT(*) FROM batch)
WHERE source_name = 'approved_hours';

INSERT INTO load_log (run_finished, source_name, rows_loaded, watermark_after)
SELECT CAST(now() AS TIMESTAMP), source_name, rows_loaded, last_value
FROM load_watermark
WHERE source_name = 'approved_hours';

SELECT * FROM load_log ORDER BY run_id DESC LIMIT 5;