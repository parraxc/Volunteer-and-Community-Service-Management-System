INSERT INTO dim_volunteer
SELECT VolunteerID, VolunteerName, CAST(BackgroundCheck AS BOOLEAN)
FROM ods.Volunteer;

INSERT INTO dim_event
SELECT e.EventID, e.EventName, e.EventDate, e.CoordinatorID, sm.StaffName
FROM ods.Event e
JOIN ods.StaffMember sm ON sm.StaffID = e.CoordinatorID;

-- the view decodes the shift-role code through the indicator tables
INSERT INTO dim_shift
SELECT sd.ShiftID, sd.EventID, sd.ShiftRole, sd.ShiftRoleDescription, sd.Capacity,
       sd.StartDateTime, sd.EndDateTime,
       ROUND(date_diff('second', sd.StartDateTime, sd.EndDateTime) / 3600.0, 2)
FROM ods.v_ShiftDecoded sd;

INSERT INTO fact_assignment
SELECT vs.VolunteerID, vs.ShiftID, s.EventID,
       CAST(strftime(e.EventDate, '%Y%m%d') AS INTEGER),
       vs.StatusName,
       CAST(st.HoldSeat AS BOOLEAN),
       vs.CheckInTime, vs.CheckOutTime,
       CASE WHEN vs.CheckOutTime IS NOT NULL
            THEN ROUND(date_diff('second', vs.CheckInTime, vs.CheckOutTime) / 3600.0, 2)
       END,
       vh.HoursWorked,
       vs.ApprovedAt,
       CAST(now() AS TIMESTAMP)
FROM ods.VolunteerShift vs
JOIN ods.Shift s              ON s.ShiftID = vs.ShiftID
JOIN ods.Event e              ON e.EventID = s.EventID
JOIN ods.AssignmentStatus st  ON st.StatusName = vs.StatusName
LEFT JOIN ods.VolunteerHours vh
       ON vh.VolunteerID = vs.VolunteerID AND vh.ShiftID = vs.ShiftID;

INSERT INTO load_watermark
SELECT 'approved_hours',
       COALESCE(MAX(approved_at), TIMESTAMP '1970-01-01 00:00:00'),
       CAST(now() AS TIMESTAMP),
       COUNT(*)
FROM fact_assignment;

-- reconciliation: warehouse row counts next to the ODS
SELECT 'dim_volunteer' AS tbl, COUNT(*) AS n,
       (SELECT COUNT(*) FROM ods.Volunteer) AS ods_n FROM dim_volunteer
UNION ALL
SELECT 'dim_event', COUNT(*), (SELECT COUNT(*) FROM ods.Event) FROM dim_event
UNION ALL
SELECT 'dim_shift', COUNT(*), (SELECT COUNT(*) FROM ods.Shift) FROM dim_shift
UNION ALL
SELECT 'fact_assignment', COUNT(*), (SELECT COUNT(*) FROM ods.VolunteerShift) FROM fact_assignment;