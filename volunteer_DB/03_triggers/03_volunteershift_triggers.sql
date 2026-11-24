DELIMITER $$

CREATE TRIGGER volunteershift_before_insert
BEFORE INSERT ON VolunteerShift
FOR EACH ROW
BEGIN
    DECLARE is_verf BOOLEAN;
    DECLARE cap INT;
    DECLARE startTime DATETIME;
    DECLARE endTime DATETIME;
    DECLARE eventDate DATE;
    DECLARE currentassignments INT DEFAULT 0;
    DECLARE overlapping INT DEFAULT 0;
    DECLARE initial BOOLEAN;
    DECLARE holdseat BOOLEAN;
    DECLARE expectscheckin BOOLEAN;
    DECLARE expectscheckout BOOLEAN;
    DECLARE needsfull BOOLEAN;

    SELECT IsInitial,HoldSeat,ExpectsCheckIn,ExpectsCheckOut
    INTO initial,holdseat,expectscheckin,expectscheckout
    FROM AssignmentStatus
    WHERE StatusName = NEW.StatusName;
    
    IF initial IS NOT FALSE TRUE THEN 
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Assignment state must be initial.';
    END IF;

   IF (NEW.CheckInTime IS NOT NULL) <> expectscheckin 
    OR (NEW.CheckOutTime IS NOT NULL) <> expectscheckout THEN 
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Attendance times do not match the status.';
    END IF;
    

    SELECT BackgroundCheck INTO is_verf
    FROM Volunteer
    WHERE VolunteerID = NEW.VolunteerID;

    IF is_verf IS NOT FALSE THEN 
        SIGNAL SQLSTATE '45500'
        SET MESSAGE_TEXT = "Volunteer's background check is false";
    END IF;

    SELECT Capacity, StartDateTime, EndDateTime
    INTO cap, startTime, endTime
    FROM Shift
    WHERE ShiftID = NEW.ShiftID
    FOR UPDATE;

    IF holdseat OR needsfull THEN 
        SELECT COUNT(*) INTO currentassignments
        FROM VolunteerShift vs
        JOIN AssignmentStatus s ON s.StatusName = vs.Status
        WHERE vs.ShiftID = NEW.ShiftID
        AND s.HoldSeat = TRUE;
    END IF;

    IF holdseat THEN 
        IF currentassignments >= cap THEN
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Shift is at capacity';
        END IF;

        SELECT COUNT (*) INTO overlapping
        FROM VolunteerShift vs
        JOIN Shift sh ON sh.ShiftID = vs.ShiftID
        JOIN AssignmentStatus s ON s.StatusName = vs.Status
        WHERE vs.VolunnterID = NEW.VolunnterID
            AND s.HoldSeat = TRUE
            AND sh.StartDateTime < endTime
            AND sh.EndDateTime > startTime;

        IF overlapping > 0 THEN 
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Volunteer has an overlapping shift';
        END IF; 
    END IF;
END $$


CREATE TRIGGER volunteershift_before_update
BEFORE UPDATE ON VolunteerShift
FOR EACH ROW
BEGIN
    DECLARE is_verf BOOLEAN;
    DECLARE cap INT;
    DECLARE startTime DATETIME;
    DECLARE endTime DATETIME;
    DECLARE eventDate DATE;
    DECLARE currentassignments INT DEFAULT 0;
    DECLARE overlapping INT DEFAULT 0;
    DECLARE derived VARCHAR(40);
    DECLARE attendanceAction VARCHAR(10);
    DECLARE initial BOOLEAN;
    DECLARE holdseat BOOLEAN;
    DECLARE expectscheckin BOOLEAN;
    DECLARE expectscheckout BOOLEAN;
    DECLARE needsfull BOOLEAN;
    DECLARE old_holdseat BOOLEAN;
    DECLARE username VARCHAR(32);
    DECLARE staffrole VARCHAR(20);
    DECLARE valid BOOLEAN:

    IF OLD.ApprovedBy IS NOT NULL AND OLD.ApprovedAt IS NOT NULL THEN 
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Cannot change row once approved';
    END IF;

    IF OLD.VolunnterID <> NEW.VolunnterID OR OLD.ShiftID <> NEW.ShiftID THEN 
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = "Can't change volunteershift fields after insertion.";
    END IF;

    SET attendanceAction = NULL;
    SET derived = NULL;

    IF NEW.CheckOutTime IS NOT NULL AND OLD.CheckOutTime IS NULL THEN
        IF NEW.CheckInTime IS NULL THEN 
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Check-out requires a check-in time';
        END IF:
        SET attendanceAction = 'CHECK_OUT';
    ELSEIF NEW.CheckInTime IS NOT NULL AND OLD.CheckInTime IS NULL THEN 
        SET attendanceAction = "CHECK_IN";
    END IF;

    IF attendanceAction IS NOT NULL THEN 
        SELECT StatusName INTO derived
        FROM AssignmentStatus
        WHERE SetByEvent = attendanceAction;

        IF derived IS NULL THEN 
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'No status is configured for this attendance action';
        END IF;

        IF NEW.Status <> OLD.Status AND NEW.Status <> derived THEN
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Requested status contradicts the recorded times';
        END IF;

        SET NEW.Status = derived;
    END IF;


    SELECT HoldSeat INTO old_holdseat
    FROM AssignmentStatus
    WHERE StatusName = OLD.Status;

    SELECT IsInitial,HoldSeat,ExpectsCheckIn,ExpectsCheckOut
    INTO initial,holdseat,expectscheckin,expectscheckout
    FROM AssignmentStatus
    WHERE StatusName = NEW.Status;

    IF old_holdseat IS NULL OR exist IS NULL THEN 
         SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Requested status does not exist';
    END IF;

    IF OLD.StatusName <> NEW.StatusName 
        OR NOT ((OLD.CheckInTime <=> NEW.CheckInTime) 
            AND (OLD.CheckOutTime <=> NEW.CheckOutTime)) THEN 
        
        SET username = SUBSTRING_INDEX(USER(), '@', 1);

        SELECT StaffRole INTO staffrole
        FROM StaffMember
        WHERE DbUsername = username;

        SELECT EXISTS (
            SELECT 1 
            FROM AssignmentTransition
            WHERE FromStatus = OLD.Status
            AND ToStatus = NEW.Status
            AND UserRole = staffrole;
        ) INTO valid;

        IF valid IS NOT TRUE THEN 
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Assigment transition is not valid';
        END IF;
    END IF;

     IF (NEW.CheckInTime IS NOT NULL) <> v_expects_in
       OR (NEW.CheckOutTime IS NOT NULL) <> v_expects_out THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Attendance times do not match the status';
    END IF;

    SELECT s.StartDateTime, s.EndDateTime, e.EventDate
    INTO startTime, endTime, EventDate
    FROM Shift s
    INNER JOIN Event e ON e.EventID = s.EventID
    WHERE s.ShiftID = NEW.ShiftID;

    IF NEW.CheckInTime IS NOT NULL AND NOT (NEW.CheckInTime <=> OLD.CheckInTime)
       AND (NEW.CheckInTime < startTime OR NEW.CheckInTime >= endTime) THEN
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Check-in must be within the shift';
    END IF;

    IF NEW.CheckOutTime IS NOT NULL AND NOT (NEW.CheckOutTime <=> OLD.CheckOutTime)
       AND DATE(NEW.CheckOutTime) <> eventDate THEN
            SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Check-out must be on the event date';
    END IF;

    IF old_holdseat IS FALSE AND holdseat IS TRUE THEN 

        SELECT BackgroundCheck INTO is_verf
        FROM Volunteer
        WHERE VolunteerID = NEW.VolunteerID;

        IF is_verf IS NOT FALSE THEN 
            SIGNAL SQLSTATE '45500'
            SET MESSAGE_TEXT = "Volunteer's background check is false";
        END IF;

        SELECT Capacity, StartDateTime, EndDateTime
        INTO cap, startTime, endTime
        FROM Shift
        WHERE ShiftID = NEW.ShiftID
        FOR UPDATE;

        IF holdseat OR needsfull THEN 
            SELECT COUNT(*) INTO currentassignments
            FROM VolunteerShift vs
            JOIN AssignmentStatus s ON s.StatusName = vs.Status
            WHERE vs.ShiftID = NEW.ShiftID
            AND s.HoldSeat = TRUE;
        END IF;

        IF holdseat THEN 
            IF currentassignments >= cap THEN
                SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Shift is at capacity';
            END IF;

            SELECT COUNT (*) INTO overlapping
            FROM VolunteerShift vs
            JOIN Shift sh ON sh.ShiftID = vs.ShiftID
            JOIN AssignmentStatus s ON s.StatusName = vs.Status
            WHERE vs.VolunnterID = NEW.VolunnterID
                AND s.HoldSeat = TRUE
                AND sh.StartDateTime < endTime
                AND sh.EndDateTime > startTime;

            IF overlapping > 0 THEN 
                SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Volunteer has an overlapping shift';
            END IF; 
        END IF;
    END IF;
    
END  $$


CREATE TRIGGER volunteershift_before_delete
BEFORE DELETE ON VolunteerShift
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000'
    SET MESSAGE_TEXT = 'Deletion from the voluneershift is strictly prohibited.';
END  $$

DELIMITER ;
