INSERT INTO Role (RoleName, MysqlRole) VALUES
    ('Manager', 'manager_role'),
    ('Event Coordinator', 'coordinator_role'),
    ('Staff Member', 'staff_role');

INSERT INTO Asset (AssetName, AssetType) VALUES
    ('StaffMember','TABLE'), ('Event','TABLE'), ('Shift','TABLE'), ('Volunteer','TABLE'),
    ('Skill','TABLE'), ('VolunteerSkill','TABLE'), ('VolunteerShift','TABLE'),
    ('VolunteerHours','TABLE'),
    ('SaveAssignment','PROCEDURE'), ('ApproveHours','PROCEDURE');

INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission) VALUES
    ('Manager','StaffMember','SELECT'), ('Manager','StaffMember','INSERT'), ('Manager','StaffMember','UPDATE'),
    ('Manager','Event','SELECT'), ('Manager','Event','INSERT'), ('Manager','Event','UPDATE'),
    ('Manager','Shift','SELECT'), ('Manager','Volunteer','SELECT'), ('Manager','Skill','SELECT'),
    ('Manager','VolunteerSkill','SELECT'), ('Manager','VolunteerShift','SELECT'),
    ('Manager','VolunteerHours','SELECT'),
    ('Event Coordinator','Event','SELECT'),
    ('Event Coordinator','Shift','SELECT'), ('Event Coordinator','Shift','INSERT'), ('Event Coordinator','Shift','UPDATE'),
    ('Event Coordinator','Volunteer','SELECT'), ('Event Coordinator','Volunteer','INSERT'), ('Event Coordinator','Volunteer','UPDATE'),
    ('Event Coordinator','Skill','SELECT'), ('Event Coordinator','Skill','INSERT'), ('Event Coordinator','Skill','UPDATE'),
    ('Event Coordinator','VolunteerSkill','SELECT'), ('Event Coordinator','VolunteerSkill','INSERT'), ('Event Coordinator','VolunteerSkill','UPDATE'),
    ('Event Coordinator','VolunteerShift','SELECT'), ('Event Coordinator','VolunteerHours','SELECT'),
    ('Staff Member','Event','SELECT'), ('Staff Member','Shift','SELECT'), ('Staff Member','Volunteer','SELECT'),
    ('Staff Member','Skill','SELECT'), ('Staff Member','VolunteerSkill','SELECT'), ('Staff Member','VolunteerShift','SELECT');

INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission, Scope)
VALUES ('Event Coordinator','ApproveHours','EXECUTE','OWN_EVENTS'),
('Event Coordinator','SaveAssignment','EXECUTE','ALL');

INSERT INTO AssignmentStatus (StatusName,HoldSeat,IsInitial,ExpectsCheckIn,ExpectsCheckOut,RequiresFullShift,SetByEvent) VALUES
  ('Scheduled',   TRUE,  TRUE,  FALSE, FALSE, FALSE, NULL),
  ('In-Progress', TRUE,  FALSE, TRUE,  FALSE, FALSE, 'CHECK_IN'),
  ('Completed',   TRUE,  FALSE, TRUE,  TRUE,  FALSE, 'CHECK_OUT'),
  ('No-Show',     TRUE,  FALSE, FALSE, FALSE, FALSE, NULL),
  ('Cancelled',   FALSE, FALSE, FALSE, FALSE, FALSE, NULL);

INSERT INTO AssignmentTransition (FromStatus,ToStatus,StaffRole) VALUES
    ('Scheduled',   'In-Progress', 'Event Coordinator'),
    ('Scheduled',   'Completed',   'Event Coordinator'),
    ('Scheduled',   'No-Show',     'Event Coordinator'),
    ('Scheduled',   'Cancelled',   'Event Coordinator'),
    ('In-Progress', 'Completed',   'Event Coordinator'),
    ('Cancelled',   'Scheduled',   'Event Coordinator'),
    ('In-Progress', 'In-Progress', 'Event Coordinator'), 
    ('Completed',   'Completed',   'Event Coordinator');

INSERT INTO AssignmentTransition (FromStatus, ToStatus, StaffRole) VALUES
    ('Scheduled',   'In-Progress', 'Manager'),
    ('Scheduled',   'Completed',   'Manager'),
    ('Scheduled',   'No-Show',     'Manager'),
    ('Scheduled',   'Cancelled',   'Manager'),
    ('In-Progress', 'Completed',   'Manager'),
    ('Cancelled',   'Scheduled',   'Manager'),
    ('In-Progress', 'In-Progress', 'Manager'),
    ('Completed',   'Completed',   'Manager');

INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission, Scope) VALUES
    ('Manager', 'SaveAssignment', 'EXECUTE', 'ALL'),
    ('Manager', 'ApproveHours',   'EXECUTE', 'ALL');


INSERT INTO Asset (AssetName, AssetType) VALUES
    ('Indicator','TABLE'), ('IndicatorValue','TABLE'), ('IndicatorBinding','TABLE');

INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission) VALUES
    ('Manager','Indicator','SELECT'),
    ('Manager','IndicatorValue','SELECT'), ('Manager','IndicatorValue','INSERT'), ('Manager','IndicatorValue','UPDATE'),
    ('Manager','IndicatorBinding','SELECT'),
    ('Event Coordinator','Indicator','SELECT'), ('Event Coordinator','IndicatorValue','SELECT'), ('Event Coordinator','IndicatorBinding','SELECT'),
    ('Staff Member','Indicator','SELECT'), ('Staff Member','IndicatorValue','SELECT'), ('Staff Member','IndicatorBinding','SELECT');

INSERT INTO Indicator (IndicatorName, Description) VALUES
    ('SHIFT_ROLE', 'The kind of work a shift covers');

INSERT INTO IndicatorValue (IndicatorName, ValueCode, Description, DisplayOrder) VALUES
    ('SHIFT_ROLE','DRIVER',   'Delivery Driver',    1),
    ('SHIFT_ROLE','SORTING',  'Food Sorting',       2),
    ('SHIFT_ROLE','COOKING',  'Cooking',            3),
    ('SHIFT_ROLE','CLEANUP',  'Clean-Up',           4),
    ('SHIFT_ROLE','GREETER',  'Greeter',            5),
    ('SHIFT_ROLE','COSTUME',  'Costume Characters', 6),
    ('SHIFT_ROLE','GIVEAWAY', 'Giveaways',          7),
    ('SHIFT_ROLE','FLOATER',  'Floaters',           8),
    ('SHIFT_ROLE','PARKING',  'Parking Helper',     9);

INSERT INTO IndicatorBinding (TableName, ColumnName, IndicatorName) VALUES
    ('Shift', 'ShiftRole', 'SHIFT_ROLE');

INSERT INTO Asset (AssetName, AssetType) VALUES
    ('v_IndicatorValues','VIEW'), ('v_ShiftDecoded','VIEW');

INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission) VALUES
    ('Manager','v_IndicatorValues','SELECT'), ('Manager','v_ShiftDecoded','SELECT'),
    ('Event Coordinator','v_IndicatorValues','SELECT'), ('Event Coordinator','v_ShiftDecoded','SELECT'),
    ('Staff Member','v_IndicatorValues','SELECT'), ('Staff Member','v_ShiftDecoded','SELECT');




-- Reports and the client need to read which statuses exist and which hold a seat.
INSERT INTO Asset (AssetName, AssetType) VALUES ('AssignmentStatus','TABLE');
INSERT INTO RoleEntitlement (StaffRole, AssetName, Permission, Scope) VALUES
  ('Manager','AssignmentStatus','SELECT','ALL'),
  ('Event Coordinator','AssignmentStatus','SELECT','ALL'),
  ('Staff Member','AssignmentStatus','SELECT','ALL');
