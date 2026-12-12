DELIMITER $$

CREATE DEFINER = 'volunteer_proc'@'localhost' PROCEDURE ApproveHours (IN p_volunteerID INT, IN p_shiftID INT)
SQL SECURITY DEFINER
COMMENT 'schema_version=1'
BEGIN
    DECLARE v_staff_id     INT;
    DECLARE v_staff_role   VARCHAR(20);
    DECLARE v_scope        VARCHAR(10);
    DECLARE v_volunteer_id INT;
    DECLARE v_event_id     INT;
    DECLARE v_coord_id     INT;
    DECLARE v_status       VARCHAR(40);
    DECLARE v_checkin      DATETIME;
    DECLARE v_checkout     DATETIME;
    DECLARE v_approved_at  DATETIME(6);
    DECLARE v_hours        DECIMAL(8,2);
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
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '40001'
            SET MESSAGE_TEXT = 'Retry: Another change was in progress, nothing was saved; run it again';
    END;

    DECLARE EXIT HANDLER FOR SQLSTATE '45100', SQLSTATE '45200', SQLSTATE '45300',
                             SQLSTATE '45400', SQLSTATE '45900'
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
        SET @audit_request_id=NULL;
        RESIGNAL;
    END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45200' SET MESSAGE_TEXT = 'Conflict: Hours for this assignment already exist';
    END;

    DECLARE EXIT HANDLER FOR 1452
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = 'Invalid: A referenced record does not exist';
    END;

    DECLARE EXIT HANDLER FOR 3819
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
        SET @audit_request_id=NULL;
        SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT = 'Invalid: A value breaks a table rule (check constraint)';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_audit_state=RETURNED_SQLSTATE,
            v_audit_errno=MYSQL_ERRNO,v_audit_message=MESSAGE_TEXT;
        ROLLBACK;
        CALL RecordRejectedAttempt(v_audit_request,'ApproveHours','VolunteerShift',
            CAST(JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID) AS CHAR),
            v_audit_state,v_audit_errno,v_audit_message,
            JSON_OBJECT('VolunteerID',p_VolunteerID,'ShiftID',p_ShiftID));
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

    SELECT Scope INTO v_scope
    FROM RoleEntitlement
    WHERE StaffRole  = v_staff_role
      AND AssetName  = 'ApproveHours'
      AND Permission = 'EXECUTE';

    IF v_scope IS NULL THEN
        SET v_msg = CONCAT('Forbidden: Role ', v_staff_role, ' may not approve hours');
        SIGNAL SQLSTATE '45400' SET MESSAGE_TEXT = v_msg;
    END IF;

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

    SELECT EventID INTO v_event_id
    FROM Shift
    WHERE ShiftID = p_ShiftID
    FOR UPDATE;

     IF v_event_id IS NULL THEN
        SET v_msg = CONCAT('Not_found: Shift ', p_ShiftID, ' does not exist');
        SIGNAL SQLSTATE '45300' SET MESSAGE_TEXT = v_msg;
    END IF;

    SELECT CoordinatorID INTO v_coord_id
    FROM Event
    WHERE EventID = v_event_id
    FOR UPDATE;

    SELECT EventID INTO v_event_id
    FROM Shift
    WHERE ShiftID = p_shiftID
    FOR UPDATE;

   SELECT StatusName, CheckInTime, CheckOutTime, ApprovedAt
    INTO v_status, v_checkin, v_checkout, v_approved_at
    FROM VolunteerShift
    WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID
    FOR UPDATE;

    IF v_status IS NULL THEN
        SET v_msg = CONCAT('Not_found: Volunteer ', p_VolunteerID,
                           ' has no assignment on shift ', p_ShiftID);
        SIGNAL SQLSTATE '45300' SET MESSAGE_TEXT = v_msg;
    END IF;

     IF v_scope = 'OWN_EVENTS' AND (v_coord_id IS NULL OR v_coord_id <> v_staff_id) THEN
        SET v_msg = CONCAT('Forbidden: Only the coordinator of event ', v_event_id,
                           ' can approve these hours');
        SIGNAL SQLSTATE '45400' SET MESSAGE_TEXT = v_msg;
    END IF;

     IF v_approved_at IS NOT NULL
       OR EXISTS (SELECT 1 FROM VolunteerHours
                  WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID) THEN
        SIGNAL SQLSTATE '45200'
            SET MESSAGE_TEXT = 'Conflict: Hours for this assignment are already approved';
    END IF;

    IF v_status <> 'Completed' OR v_checkin IS NULL OR v_checkout IS NULL THEN
        SET v_msg = CONCAT('Conflict: Only a Completed assignment can be approved (this one is ',
                           v_status, ')');
        SIGNAL SQLSTATE '45200' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_hours = ROUND(TIMESTAMPDIFF(SECOND, v_checkin , v_checkout) / 3600.0, 2);

      IF v_hours <= 0 THEN
        SIGNAL SQLSTATE '45100'
            SET MESSAGE_TEXT = 'Invalid: Attendance is too short to record approved hours';
    END IF;

    UPDATE VolunteerShift
    SET ApprovedBy = v_staff_id,
        ApprovedAt = UTC_TIMESTAMP(6)
    WHERE VolunteerID = p_VolunteerID AND ShiftID = p_ShiftID;

    INSERT INTO VolunteerHours (VolunteerID, ShiftID, HoursWorked)
    VALUES (p_VolunteerID, p_ShiftID, v_hours);

    COMMIT;
    SET @audit_request_id=NULL;

    SELECT p_VolunteerID AS VolunteerID,
           p_ShiftID     AS ShiftID,
           v_hours       AS HoursApproved;

END $$

DELIMITER ;
