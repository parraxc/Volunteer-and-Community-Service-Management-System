DELIMITER $$
CREATE TRIGGER staffmember_before_update
BEFORE UPDATE ON StaffMember
FOR EACH ROW
BEGIN
    IF OLD.StaffRole = 'Event Coordinator'
       AND NEW.StaffRole <> 'Event Coordinator'
       AND EXISTS (SELECT 1 FROM Event e WHERE e.CoordinatorID = OLD.StaffID) THEN
        SIGNAL SQLSTATE '45200'
            SET MESSAGE_TEXT = 'Conflict: Role cannot change while this person coordinates an event';
    END IF;
END $$
DELIMITER ;
