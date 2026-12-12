-- Schema version 2: the index that the scale study (scripts/scale_study.py, S1/S2)
-- proved useful: a week of check-ins went from a table scan to a covering index range scan.
-- Data is not touched. The last statement records the version.
ALTER TABLE VolunteerShift ADD INDEX ix_vs_checkin_out (CheckInTime, CheckOutTime);

INSERT INTO SchemaVersion (Version, Description)
VALUES (2, 'covering index on VolunteerShift (CheckInTime, CheckOutTime) from the scale study');
