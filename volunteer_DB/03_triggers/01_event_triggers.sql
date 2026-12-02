DELIMITER $$

CREATE TRIGGER Event_before_insert
BEFORE INSERT ON Event
FOR EACH ROW 
BEGIN
    DECLARE is_coord INT DEFAULT(0);
    DECLARE v_msg VARCHAR(128);


    SELECT COUNT(*) INTO is_coord
    FROM StaffMember
    WHERE StaffID = NEW.CoordinatorID
        AND StaffRole = 'Event Coordinator';

    IF is_coord = 0 THEN
         SET v_msg = CONCAT('invalid: staff member ', NEW.CoordinatorID,
                           ' is not an Event Coordinator');
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
    END IF;

END $$

CREATE TRIGGER Event_before_update
BEFORE UPDATE ON Event
FOR EACH ROW
BEGIN
    DECLARE is_coord INT DEFAULT 0;
    DECLARE has_shift INT DEFAULT 0;
    DECLARE v_msg VARCHAR(128);


    SELECT COUNT(*) INTO is_coord
    FROM StaffMember
    WHERE StaffID = NEW.CoordinatorID
      AND StaffRole = 'Event Coordinator';

    SELECT COUNT(*) INTO has_shift
    FROM Shift
    WHERE EventID = OLD.EventID;

    IF (is_coord = 0) THEN
        SET v_msg = CONCAT('invalid: staff member ', NEW.CoordinatorID,
                           ' is not an Event Coordinator');
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
    END IF;   

    IF NOT (NEW.EventDate <=> OLD.EventDate) AND has_shift > 0 THEN
          SIGNAL SQLSTATE '45200'
            SET MESSAGE_TEXT = 'conflict: event date cannot change once the event has shifts';
    END IF;
END $$

DELIMITER ;

    
    