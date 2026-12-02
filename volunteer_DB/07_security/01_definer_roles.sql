GRANT SELECT                 ON volunteer_db.StaffMember    TO 'volunteer_proc'@'localhost';
GRANT SELECT, UPDATE         ON volunteer_db.Volunteer      TO 'volunteer_proc'@'localhost';
GRANT SELECT, UPDATE         ON volunteer_db.Shift          TO 'volunteer_proc'@'localhost';
GRANT SELECT, UPDATE         ON volunteer_db.Event          TO 'volunteer_proc'@'localhost';
GRANT SELECT, INSERT, UPDATE ON volunteer_db.VolunteerShift TO 'volunteer_proc'@'localhost';
GRANT SELECT, INSERT         ON volunteer_db.VolunteerHours TO 'volunteer_proc'@'localhost';
GRANT EXECUTE ON PROCEDURE volunteer_db.SaveAssignment TO 'volunteer_proc'@'localhost';
GRANT EXECUTE ON PROCEDURE volunteer_db.ApproveHours   TO 'volunteer_proc'@'localhost';
GRANT SELECT ON volunteer_db.RoleEntitlement TO 'volunteer_proc'@'localhost';