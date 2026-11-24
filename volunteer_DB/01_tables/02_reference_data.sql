INSERT INTO ROLE (RoleID, StaffRole) VALUES
    ("Manager"), ("Event Coordinator"),("Staff Member");

INSERT INTO AssignmentStatus (StatusName,HoldSeat,IsInitial,ExpectsCheckIn,ExpectsCheckOut,NeedsFullShift,SetByAction) VALUES
  ('Scheduled',   TRUE,  TRUE,  FALSE, FALSE, FALSE, NULL),
  ('In-Progress', TRUE,  FALSE, TRUE,  FALSE, FALSE, 'CHECK_IN'),
  ('Completed',   TRUE,  FALSE, TRUE,  TRUE,  FALSE, 'CHECK_OUT'),
  ('No-Show',     TRUE,  FALSE, FALSE, FALSE, FALSE, NULL),
  ('Cancelled',   FALSE, FALSE, FALSE, FALSE, FALSE, NULL);

INSERT INTO AssignmentTransition (FromStatus,ToStatus,UserRole) VALUES
    ('Scheduled',   'In-Progress', 'Event Coordinator'),
    ('Scheduled',   'Completed',   'Event Coordinator'),
    ('Scheduled',   'No-Show',     'Event Coordinator'),
    ('Scheduled',   'Cancelled',   'Event Coordinator'),
    ('In-Progress', 'Completed',   'Event Coordinator'),
    ('Cancelled',   'Scheduled',   'Event Coordinator'),
    ('In-Progress', 'In-Progress', 'Event Coordinator'), 
    ('Completed',   'Completed',   'Event Coordinator');







