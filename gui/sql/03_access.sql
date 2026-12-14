GRANT SELECT,INSERT,UPDATE ON volunteer_db.Volunteer TO 'volunteer_proc'@'localhost';
GRANT SELECT ON volunteer_db.GuiEntity TO 'volunteer_proc'@'localhost';
GRANT SELECT ON volunteer_db.GuiField TO 'volunteer_proc'@'localhost';
GRANT SELECT ON volunteer_db.AssignmentTransition TO 'volunteer_proc'@'localhost';
GRANT SELECT ON volunteer_db.Role TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT,UPDATE ON volunteer_db.StaffMember TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT ON volunteer_db.Event TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT ON volunteer_db.Shift TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT,UPDATE ON volunteer_db.Skill TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT,UPDATE ON volunteer_db.VolunteerSkill TO 'volunteer_proc'@'localhost';
GRANT SELECT,INSERT,UPDATE ON volunteer_db.IndicatorValue TO 'volunteer_proc'@'localhost';
GRANT EXECUTE ON PROCEDURE volunteer_db.GuiSession TO 'volunteer_proc'@'localhost';
GRANT EXECUTE ON PROCEDURE volunteer_db.GuiSaveRecord TO 'volunteer_proc'@'localhost';
INSERT INTO Asset(AssetName,AssetType) VALUES ('GuiSession','PROCEDURE'),('GuiSaveRecord','PROCEDURE')
ON DUPLICATE KEY UPDATE AssetType=VALUES(AssetType);
INSERT INTO RoleEntitlement(StaffRole,AssetName,Permission,Scope) VALUES
 ('Manager','GuiSession','EXECUTE','ALL'),('Event Coordinator','GuiSession','EXECUTE','ALL'),
 ('Staff Member','GuiSession','EXECUTE','ALL'),('Manager','GuiSaveRecord','EXECUTE','ALL'),
 ('Event Coordinator','GuiSaveRecord','EXECUTE','ALL')
ON DUPLICATE KEY UPDATE Scope=VALUES(Scope);
GRANT EXECUTE ON PROCEDURE volunteer_db.GuiSession TO 'manager_role','coordinator_role','staff_role';
GRANT EXECUTE ON PROCEDURE volunteer_db.GuiSaveRecord TO 'manager_role','coordinator_role';
