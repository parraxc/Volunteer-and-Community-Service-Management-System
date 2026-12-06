DELIMITER $$

CREATE TRIGGER Shift_before_insert
BEFORE INSERT ON Shift
FOR EACH ROW
BEGIN
    DECLARE v_event_date DATE;
    DECLARE v_check      VARCHAR(10);
    DECLARE v_msg        VARCHAR(128);

    SELECT EventDate INTO v_event_date
    FROM Event
    WHERE EventID = NEW.EventID;

    IF DATE(NEW.StartDateTime) <> v_event_date
       OR DATE(NEW.EndDateTime) <> v_event_date THEN
        SIGNAL SQLSTATE '45100'
            SET MESSAGE_TEXT = 'invalid: a shift must start and end on its event''s date';
    END IF;

    SET v_check = fn_indicator_check('Shift', 'ShiftRole', NEW.ShiftRole);
    IF v_check = 'UNBOUND' THEN
        SIGNAL SQLSTATE '45900'
            SET MESSAGE_TEXT = 'critical: Shift.ShiftRole has no indicator binding';
    ELSEIF v_check = 'UNKNOWN' THEN
        SET v_msg = CONCAT('invalid: ''', LEFT(NEW.ShiftRole, 40), ''' is not a valid value for ShiftRole');
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
    ELSEIF v_check = 'INACTIVE' THEN
        SET v_msg = CONCAT('invalid: ''', LEFT(NEW.ShiftRole, 40), ''' is no longer an active value for ShiftRole');
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
    END IF;
END $$

CREATE TRIGGER Shift_before_update
BEFORE UPDATE ON Shift
FOR EACH ROW
BEGIN
    DECLARE v_event_date      DATE;
    DECLARE v_has_assignments INT DEFAULT 0;
    DECLARE v_check           VARCHAR(10);
    DECLARE v_msg             VARCHAR(128);

    SELECT EventDate INTO v_event_date
    FROM Event
    WHERE EventID = NEW.EventID;

    SELECT COUNT(*) INTO v_has_assignments
    FROM VolunteerShift
    WHERE ShiftID = OLD.ShiftID;

    IF (NOT (NEW.StartDateTime <=> OLD.StartDateTime)
        OR NOT (NEW.EndDateTime <=> OLD.EndDateTime)
        OR NOT (NEW.EventID <=> OLD.EventID))
       AND (DATE(NEW.StartDateTime) <> v_event_date
            OR DATE(NEW.EndDateTime) <> v_event_date) THEN
        SIGNAL SQLSTATE '45100'
            SET MESSAGE_TEXT = 'invalid: a shift must start and end on its event''s date';
    END IF;

    IF v_has_assignments > 0
       AND (NOT (NEW.StartDateTime <=> OLD.StartDateTime)
            OR NOT (NEW.EndDateTime <=> OLD.EndDateTime)
            OR NOT (NEW.Capacity <=> OLD.Capacity)
            OR NOT (NEW.EventID <=> OLD.EventID)) THEN
        SIGNAL SQLSTATE '45200'
            SET MESSAGE_TEXT = 'conflict: shift times, capacity, and event cannot change once volunteers are assigned';
    END IF;

    IF NOT (NEW.ShiftRole <=> OLD.ShiftRole) THEN
        SET v_check = fn_indicator_check('Shift', 'ShiftRole', NEW.ShiftRole);
        IF v_check = 'UNBOUND' THEN
            SIGNAL SQLSTATE '45900'
                SET MESSAGE_TEXT = 'critical: Shift.ShiftRole has no indicator binding';
        ELSEIF v_check = 'UNKNOWN' THEN
            SET v_msg = CONCAT('invalid: ''', LEFT(NEW.ShiftRole, 40), ''' is not a valid value for ShiftRole');
            SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
        ELSEIF v_check = 'INACTIVE' THEN
            SET v_msg = CONCAT('invalid: ''', LEFT(NEW.ShiftRole, 40), ''' is no longer an active value for ShiftRole');
            SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END $$

DELIMITER ;