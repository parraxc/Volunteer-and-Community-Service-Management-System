DROP PROCEDURE IF EXISTS SaveAssignment;
DELIMITER $$

CREATE DEFINER = 'volunteer_proc'@'localhost' PROCEDURE SaveAssignment (
    IN p_VolunteerID  INT,
    IN p_ShiftID      INT,
    IN p_Status       VARCHAR(40),
    IN p_CheckInTime  DATETIME,
    IN p_CheckOutTime DATETIME
)
SQL SECURITY DEFINER
COMMENT 'schema_version=1'
BEGIN
    DECLARE v_staff_id     INT;
    DECLARE v_staff_role   VARCHAR(20);
    DECLARE v_volunteer_id INT;
    DECLARE v_shift_id     INT;
    DECLARE v_cap          INT;
    DECLARE v_shift_end    DATETIME;
    DECLARE v_existing     INT;
    DECLARE v_initial      VARCHAR(40);
    DECLARE v_action       VARCHAR(10);
    DECLARE v_seats        INT DEFAULT 0;
    DECLARE v_early        INT DEFAULT 0;
    DECLARE v_errno        INT;
    DECLARE v_text         VARCHAR(200);
    DECLARE v_msg          VARCHAR(128);
    DECLARE v_audit_request CHAR(36) DEFAULT (UUID());
    DECLARE v_audit_state CHAR(5);
    DECLARE v_audit_errno INT;
    DECLARE v_audit_message VARCHAR(1024);

    DECLARE EXIT HANDLER FOR 1205, 1213
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '40001'
            SET MESSAGE_TEXT = 'Retry: another change was in progress, nothing was saved; run it again';
    END;

    DECLARE EXIT HANDLER FOR SQLSTATE '45100', SQLSTATE '45200', SQLSTATE '45300',
                             SQLSTATE '45400', SQLSTATE '45900'
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        RESIGNAL;
    END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45200' SET MESSAGE_TEXT = 'Conflict: That record already exists';
    END;

    DECLARE EXIT HANDLER FOR 1452
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = 'Invalid: a referenced record does not exist';
    END;

    DECLARE EXIT HANDLER FOR 3819
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = 'Invalid: A value breaks a table rule (check constraint)';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'SaveAssignment','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID,'RequestedStatus',p_Status,'CheckInTime',p_CheckInTime,'CheckOutTime',p_CheckOutTime));
        SET @audit_request_id=NULL;
        SET v_msg = LEFT(CONCAT('Critical: Unexpected error ', v_audit_errno, ': ', v_audit_message), 128);
        SIGNAL SQLSTATE '45900' SET MESSAGE_TEXT = v_msg;
    END;

    SET @audit_request_id=v_audit_request;

    SELECT StaffID, StaffRole INTO v_staff_id, v_staff_role
    FROM StaffMember
    WHERE DbUsername COLLATE utf8mb4_bin = SUBSTRING_INDEX(USER(), '@', 1);

    IF v_staff_id IS NULL THEN
        SIGNAL SQLSTATE '45400'
            SET MESSAGE_TEXT = 'Forbidden: You are not a registered staff member';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM RoleEntitlement
                   WHERE StaffRole  = v_staff_role
                     AND AssetName  = 'SaveAssignment'
                     AND Permission = 'EXECUTE') THEN
        SET v_msg = CONCAT('Forbidden: Role ', v_staff_role, ' may not run SaveAssignment');
        SIGNAL SQLSTATE '45400' SET MESSAGE_TEXT = v_msg;
    END IF;

    IF p_Status IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM AssignmentStatus WHERE StatusName = p_Status) THEN
        SET v_msg = CONCAT('Invalid: Status ', p_Status, ' does not exist');
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
    END IF;

    SELECT StatusName INTO v_initial
    FROM AssignmentStatus
    WHERE IsInitial = TRUE
    LIMIT 1;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SELECT VolunteerID INTO v_volunteer_id
    FROM Volunteer
    WHERE VolunteerID = p_VolunteerID
    FOR UPDATE;

    IF v_volunteer_id IS NULL THEN
        SET v_msg = CONCAT('Not_found: Volunteer ', p_VolunteerID, ' does not exist');
        SIGNAL SQLSTATE '45300' SET MESSAGE_TEXT = v_msg;
    END IF;

    SELECT ShiftID, Capacity, EndDateTime INTO v_shift_id, v_cap, v_shift_end
    FROM Shift
    WHERE ShiftID = p_ShiftID
    FOR UPDATE;

    IF v_shift_id IS NULL THEN
        SET v_msg = CONCAT('Not_found: Shift ', p_ShiftID, ' does not exist');
        SIGNAL SQLSTATE '45300' SET MESSAGE_TEXT = v_msg;
    END IF;

    SELECT VolunteerID INTO v_existing
    FROM VolunteerShift
    WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID
    FOR UPDATE;

    IF v_existing IS NULL THEN
        IF (p_Status IS NOT NULL AND p_Status <> v_initial)
           OR p_CheckInTime IS NOT NULL OR p_CheckOutTime IS NOT NULL THEN
            SET v_msg = CONCAT('Invalid: A new assignment must be ', v_initial,
                               ' with no attendance times');
            SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = v_msg;
        END IF;

        INSERT INTO VolunteerShift (VolunteerID, ShiftID, StatusName)
        VALUES (p_VolunteerID, p_ShiftID, v_initial);

        SET v_action = 'ASSIGNED';
    ELSE
        IF p_Status IS NULL AND p_CheckInTime IS NULL AND p_CheckOutTime IS NULL THEN
            SET v_msg = CONCAT('Conflict: Volunteer ', p_VolunteerID,
                               ' is already assigned to shift ', p_ShiftID);
            SIGNAL SQLSTATE '45200' SET MESSAGE_TEXT = v_msg;
        END IF;

        UPDATE VolunteerShift
        SET StatusName   = COALESCE(p_Status, StatusName),
            CheckInTime  = COALESCE(p_CheckInTime, CheckInTime),
            CheckOutTime = COALESCE(p_CheckOutTime, CheckOutTime)
        WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID;

        SET v_action = 'UPDATED';
    END IF;

    SELECT COUNT(*) INTO v_seats
    FROM VolunteerShift vs
    JOIN AssignmentStatus s ON s.StatusName = vs.StatusName
    WHERE vs.ShiftID = p_ShiftID AND s.HoldSeat = TRUE;

    COMMIT;
    SET @audit_request_id=NULL;

    SELECT v_action AS Result, VolunteerID, ShiftID, StatusName, CheckInTime, CheckOutTime
    FROM VolunteerShift
    WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID;

    SET v_msg = NULL;
    IF p_CheckOutTime IS NOT NULL AND p_CheckOutTime < v_shift_end THEN
        SET v_early = TIMESTAMPDIFF(MINUTE, p_CheckOutTime, v_shift_end);
        SET v_msg = CONCAT('Check-out is ', v_early, ' minutes before the shift ends');
    END IF;

    IF v_seats >= v_cap AND (v_action = 'ASSIGNED' OR p_Status <=> v_initial) THEN
        SET v_msg = CONCAT_WS('; ', v_msg, CONCAT('Shift ', p_ShiftID, ' is now full (', v_seats, ' of ', v_cap, ')'));
    END IF;

    -- A call can deliver only one warning: every SIGNAL, and every IF evaluated after one,
    -- clears the warnings before it. So the conditions are decided first and reported by a
    -- single SIGNAL that is the last statement of the procedure.
    IF v_msg IS NOT NULL THEN
        SET v_msg = CONCAT('Warning: ', v_msg);
        SIGNAL SQLSTATE '01000' SET MESSAGE_TEXT = v_msg;
    END IF;
END $$

DELIMITER ;