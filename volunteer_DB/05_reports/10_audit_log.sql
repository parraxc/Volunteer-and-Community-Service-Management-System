USE volunteer_db;

-- RQ-10: MANAGER ONLY. All NULL filters = full audit history, one row per changed attribute.
-- Timestamps are UTC; the interval is [start,end). @report_record_id is an exact RecordKey.
SELECT a.EntityName, a.RecordKey, a.VersionId, a.ChangedAt, a.RequestId,
       a.SystemActor, a.StaffId, a.HumanActor, a.Operation,
       a.AttributeName, a.OldValue, a.NewValue
FROM v_AuditTrail a
WHERE (@report_table IS NULL OR a.EntityName = @report_table)
  AND (@report_record_id IS NULL OR a.RecordKey = @report_record_id)
  AND (@report_staff_id IS NULL OR a.StaffId = @report_staff_id)
  AND (@report_audit_start IS NULL OR a.ChangedAt >= @report_audit_start)
  AND (@report_audit_end IS NULL OR a.ChangedAt < @report_audit_end)
ORDER BY a.ChangedAt DESC, a.VersionId DESC;
