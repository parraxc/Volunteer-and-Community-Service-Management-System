USE volunteer_db;

-- ---------- snapshots of MySQL's own tables, normalised for comparison ----------
DROP TEMPORARY TABLE IF EXISTS tmp_role_edges, tmp_default_roles, tmp_accounts,
                               tmp_table_grants, tmp_proc_grants;

CREATE TEMPORARY TABLE tmp_role_edges AS
SELECT CONVERT(FROM_USER USING utf8mb4) AS role_name,
       CONVERT(TO_USER   USING utf8mb4) COLLATE utf8mb4_bin AS login_name
FROM mysql.role_edges;

CREATE TEMPORARY TABLE tmp_default_roles AS
SELECT CONVERT(`USER` USING utf8mb4) COLLATE utf8mb4_bin AS login_name,
       CONVERT(DEFAULT_ROLE_USER USING utf8mb4)          AS role_name
FROM mysql.default_roles;

CREATE TEMPORARY TABLE tmp_accounts AS
SELECT CONVERT(`User` USING utf8mb4) COLLATE utf8mb4_bin AS login_name
FROM mysql.`user`;

CREATE TEMPORARY TABLE tmp_table_grants AS
SELECT CONVERT(SUBSTRING_INDEX(SUBSTRING_INDEX(GRANTEE, '''', 2), '''', -1) USING utf8mb4) AS role_name,
       CONVERT(TABLE_NAME     USING utf8mb4) AS table_name,
       CONVERT(PRIVILEGE_TYPE USING utf8mb4) AS privilege
FROM information_schema.TABLE_PRIVILEGES
WHERE TABLE_SCHEMA = 'volunteer_db';

CREATE TEMPORARY TABLE tmp_proc_grants AS
SELECT CONVERT(`User` USING utf8mb4)        AS role_name,
       CONVERT(Routine_name USING utf8mb4)  AS routine_name
FROM mysql.procs_priv
WHERE Db = 'volunteer_db' AND Routine_type = 'PROCEDURE'
  AND FIND_IN_SET('Execute', Proc_priv) > 0;

-- ---------- 1. each person's MySQL role matches their StaffRole ----------
SELECT s.DbUsername, r.MysqlRole AS expected,
       IFNULL(GROUP_CONCAT(g.role_name), 'none') AS granted
FROM StaffMember s
JOIN Role r ON r.RoleName = s.StaffRole
LEFT JOIN tmp_role_edges g ON g.login_name = s.DbUsername
GROUP BY s.StaffID, s.DbUsername, r.MysqlRole
HAVING granted <> r.MysqlRole;

-- ---------- 2. the role is also the login's default (active at login) ----------
SELECT s.DbUsername, r.MysqlRole AS expected, IFNULL(d.role_name, 'none') AS default_role
FROM StaffMember s
JOIN Role r ON r.RoleName = s.StaffRole
LEFT JOIN tmp_default_roles d ON d.login_name = s.DbUsername
WHERE d.role_name IS NULL OR d.role_name <> r.MysqlRole;

-- ---------- 3. every staff member has a MySQL account ----------
SELECT s.DbUsername AS staff_without_mysql_account
FROM StaffMember s
LEFT JOIN tmp_accounts a ON a.login_name = s.DbUsername
WHERE a.login_name IS NULL;

-- ---------- 4. no login holds more than one operational role ----------
SELECT g.login_name, GROUP_CONCAT(g.role_name) AS roles_held, COUNT(*) AS n
FROM tmp_role_edges g
JOIN Role r ON r.MysqlRole = g.role_name
GROUP BY g.login_name
HAVING COUNT(*) > 1;

-- ---------- 5. no login holds an operational role without a StaffMember row ----------
SELECT g.login_name, g.role_name
FROM tmp_role_edges g
JOIN Role r ON r.MysqlRole = g.role_name
LEFT JOIN StaffMember s ON s.DbUsername = g.login_name
WHERE s.StaffID IS NULL;

-- ---------- 6. entitlement rows with no matching table or view grant ----------
SELECT r.MysqlRole AS role_name, e.AssetName, e.Permission
FROM RoleEntitlement e
JOIN Role  r ON r.RoleName  = e.StaffRole
JOIN Asset a ON a.AssetName = e.AssetName
LEFT JOIN tmp_table_grants t
       ON t.role_name = r.MysqlRole AND t.table_name = e.AssetName AND t.privilege = e.Permission
WHERE a.AssetType IN ('TABLE', 'VIEW') AND t.role_name IS NULL;

-- ---------- 7. table grants on a role with no entitlement row ----------
SELECT t.role_name, t.table_name, t.privilege
FROM tmp_table_grants t
JOIN Role r ON r.MysqlRole = t.role_name
LEFT JOIN RoleEntitlement e
       ON e.StaffRole = r.RoleName AND e.AssetName = t.table_name AND e.Permission = t.privilege
WHERE e.StaffRole IS NULL;

-- ---------- 8. entitled procedures with no EXECUTE grant ----------
SELECT r.MysqlRole AS role_name, e.AssetName
FROM RoleEntitlement e
JOIN Role  r ON r.RoleName  = e.StaffRole
JOIN Asset a ON a.AssetName = e.AssetName
LEFT JOIN tmp_proc_grants p ON p.role_name = r.MysqlRole AND p.routine_name = e.AssetName
WHERE a.AssetType = 'PROCEDURE' AND e.Permission = 'EXECUTE' AND p.role_name IS NULL;

-- ---------- 9. EXECUTE grants on a role with no entitlement row ----------
SELECT p.role_name, p.routine_name
FROM tmp_proc_grants p
JOIN Role r ON r.MysqlRole = p.role_name
LEFT JOIN RoleEntitlement e
       ON e.StaffRole = r.RoleName AND e.AssetName = p.routine_name AND e.Permission = 'EXECUTE'
WHERE e.StaffRole IS NULL;

-- ---------- 10. roles holding broad (schema-wide or global) privileges ----------
SELECT 'schema-level' AS level, CONVERT(sp.GRANTEE USING utf8mb4) AS grantee, sp.PRIVILEGE_TYPE
FROM information_schema.SCHEMA_PRIVILEGES sp
JOIN Role r ON CONVERT(sp.GRANTEE USING utf8mb4) = CONCAT('''', r.MysqlRole, '''@''%''')
UNION ALL
SELECT 'global', CONVERT(up.GRANTEE USING utf8mb4), up.PRIVILEGE_TYPE
FROM information_schema.USER_PRIVILEGES up
JOIN Role r ON CONVERT(up.GRANTEE USING utf8mb4) = CONCAT('''', r.MysqlRole, '''@''%''')
WHERE up.PRIVILEGE_TYPE <> 'USAGE';

DROP TEMPORARY TABLE IF EXISTS tmp_role_edges, tmp_default_roles, tmp_accounts,
                               tmp_table_grants, tmp_proc_grants;

-- every binding points at a real column
SELECT b.TableName, b.ColumnName
FROM IndicatorBinding b
LEFT JOIN information_schema.COLUMNS c
       ON c.TABLE_SCHEMA = DATABASE()
      AND c.TABLE_NAME   = b.TableName
      AND c.COLUMN_NAME  = b.ColumnName
WHERE c.COLUMN_NAME IS NULL;

-- every stored ShiftRole is a known code
SELECT ShiftID, ShiftRole
FROM v_ShiftDecoded
WHERE ShiftRoleDescription = '** INVALID CODE **';