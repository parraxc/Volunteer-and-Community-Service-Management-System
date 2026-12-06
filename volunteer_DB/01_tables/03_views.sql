CREATE VIEW v_RoleEntitlements AS
SELECT e.StaffRole, r.MysqlRole, a.AssetType, e.AssetName, e.Permission, e.Scope
FROM RoleEntitlement e
JOIN Role r  ON r.RoleName  = e.StaffRole
JOIN Asset a ON a.AssetName = e.AssetName;

CREATE VIEW v_IndicatorValues AS
SELECT IndicatorName, ValueCode, Description, DisplayOrder, IsActive
FROM IndicatorValue
UNION ALL
SELECT 'ASSIGNMENT_STATUS', StatusName COLLATE utf8mb4_bin, StatusName,
       ROW_NUMBER() OVER (ORDER BY StatusName), TRUE
FROM AssignmentStatus
UNION ALL
SELECT 'STAFF_ROLE', RoleName COLLATE utf8mb4_bin, RoleName,
       ROW_NUMBER() OVER (ORDER BY RoleName), TRUE
FROM Role
UNION ALL
SELECT 'SKILL', CAST(SkillCode AS CHAR) COLLATE utf8mb4_bin, SkillName, SkillCode, TRUE
FROM Skill;

CREATE VIEW v_ShiftDecoded AS
SELECT s.ShiftID, s.EventID, s.ShiftRole,
       COALESCE(iv.Description, '** INVALID CODE **') AS ShiftRoleDescription,
       s.Capacity, s.StartDateTime, s.EndDateTime
FROM Shift s
LEFT JOIN IndicatorBinding b
       ON b.TableName = 'Shift' AND b.ColumnName = 'ShiftRole'
LEFT JOIN IndicatorValue iv
       ON iv.IndicatorName = b.IndicatorName
      AND iv.ValueCode = s.ShiftRole COLLATE utf8mb4_bin;