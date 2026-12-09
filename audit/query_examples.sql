-- MANAGER connection. SQL query source for the future audit query screen.
USE volunteer_db;
SET @audit_entity='VolunteerShift';
SET @audit_key=CAST(JSON_OBJECT('VolunteerID',1,'ShiftID',1) AS CHAR);
-- Row-level grid = one changed attribute per event; before/after are JSON text.
-- Page size is capped by the service; this example requests 50 rows only.
SELECT EntityName,RecordKey,VersionId,ChangedAt,RequestId,SystemActor,HumanActor,
       Operation,AttributeName,OldValue,NewValue
FROM v_AuditTrail
WHERE EntityName=@audit_entity AND RecordKey=@audit_key
ORDER BY ChangedAt DESC,EntityName,VersionId DESC,AttributeName
LIMIT 50 OFFSET 0;
SELECT AttemptID,RequestID,AttemptedAt,SystemActor,HumanActor,ActionName,
       ReturnedSQLState,MysqlErrno,ErrorMessage,AttemptedValues
FROM AuditRejectedAttempt
WHERE EntityName=@audit_entity AND RecordKey=@audit_key
ORDER BY AttemptedAt DESC,AttemptID DESC
LIMIT 50;
-- Snapshot validity is derived in <Entity>Timeline views. A DELETE is a tombstone
-- (zero-length validity); it is not a currently existing business row.
-- Manager has no direct snapshot-table grants: select v_AuditTrail for the GUI.
