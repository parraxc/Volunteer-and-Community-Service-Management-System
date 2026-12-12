-- Infrastructure, not business history. Never store rejected attempts in a
-- trigger that participates in the transaction it is trying to survive.
CREATE USER IF NOT EXISTS 'volunteer_audit'@'localhost' ACCOUNT LOCK;
ALTER USER 'volunteer_audit'@'localhost' ACCOUNT LOCK;
-- The audit account is locked and only defines the audit views. On macOS MySQL
-- (lower_case_table_names=2) its table-level grants were not enough once a view
-- filters or orders by a history-table column (error 1356 for non-root callers),
-- so it also gets database-level SELECT. It still cannot log in.
GRANT SELECT ON volunteer_db.* TO 'volunteer_audit'@'localhost';

CREATE TABLE IF NOT EXISTS AuditRejectedAttempt (
    AttemptID BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    RequestID CHAR(36) NOT NULL,
    AttemptedAt DATETIME(6) NOT NULL,
    SystemActor VARCHAR(288) NOT NULL,
    StaffID INT NULL,
    HumanActor VARCHAR(32) NULL,
    ActionName VARCHAR(64) NOT NULL,
    EntityName VARCHAR(64) NOT NULL,
    RecordKey VARCHAR(1000) COLLATE utf8mb4_bin NOT NULL,
    ReturnedSQLState CHAR(5) NOT NULL,
    MysqlErrno INT NOT NULL,
    ErrorMessage VARCHAR(1024) NOT NULL,
    AttemptedValues JSON NOT NULL,
    INDEX AuditRejectedKey (EntityName, RecordKey(191), AttemptedAt, AttemptID),
    INDEX AuditRejectedRequest (RequestID)
) ENGINE=InnoDB;

GRANT SELECT ON volunteer_db.StaffMember TO 'volunteer_audit'@'localhost';
GRANT SELECT, INSERT, TRIGGER ON volunteer_db.AuditRejectedAttempt TO 'volunteer_audit'@'localhost';

DROP TRIGGER IF EXISTS audit_rejected_no_update;
DROP TRIGGER IF EXISTS audit_rejected_no_delete;
DELIMITER $$
CREATE DEFINER='volunteer_audit'@'localhost' TRIGGER audit_rejected_no_update
BEFORE UPDATE ON AuditRejectedAttempt FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45900' SET MESSAGE_TEXT='Critical: rejected-attempt history is append-only';
END$$
CREATE DEFINER='volunteer_audit'@'localhost' TRIGGER audit_rejected_no_delete
BEFORE DELETE ON AuditRejectedAttempt FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45900' SET MESSAGE_TEXT='Critical: rejected-attempt history is append-only';
END$$
DELIMITER ;

-- INTERNAL ONLY: the enclosing business procedure must ROLLBACK before CALL.
-- Never grant this helper to operational roles. It commits ONLY the rejection.
DROP PROCEDURE IF EXISTS RecordRejectedAttempt;
DELIMITER $$
CREATE DEFINER='volunteer_audit'@'localhost' PROCEDURE RecordRejectedAttempt(
    IN p_request CHAR(36), IN p_action VARCHAR(64), IN p_entity VARCHAR(64),
    IN p_key VARCHAR(1000), IN p_state CHAR(5), IN p_errno INT,
    IN p_message VARCHAR(1024), IN p_values JSON
)
SQL SECURITY DEFINER
COMMENT 'schema_version=1'
BEGIN
    DECLARE v_staff INT DEFAULT NULL;
    DECLARE v_human VARCHAR(32) DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45900'
            SET MESSAGE_TEXT='Critical: business change rolled back, but rejection audit could not be saved';
    END;
    SELECT MAX(s.StaffID),MAX(s.DbUsername) INTO v_staff,v_human
    FROM StaffMember s
    WHERE s.DbUsername COLLATE utf8mb4_bin=SUBSTRING_INDEX(USER(),'@',1);
    START TRANSACTION;
    INSERT INTO AuditRejectedAttempt
      (RequestID,AttemptedAt,SystemActor,StaffID,HumanActor,ActionName,
       EntityName,RecordKey,ReturnedSQLState,MysqlErrno,ErrorMessage,AttemptedValues)
    VALUES
      (p_request,UTC_TIMESTAMP(6),USER(),v_staff,v_human,p_action,
       p_entity,p_key,p_state,p_errno,p_message,p_values);
    COMMIT;
END$$
DELIMITER ;
GRANT EXECUTE ON PROCEDURE volunteer_db.RecordRejectedAttempt TO 'volunteer_audit'@'localhost';
GRANT EXECUTE ON PROCEDURE volunteer_db.RecordRejectedAttempt TO 'volunteer_proc'@'localhost';
