SELECT stmt FROM (
    SELECT 1 AS ord, MysqlRole AS role_name, '' AS asset_name,
           CONCAT('CREATE ROLE IF NOT EXISTS ''', MysqlRole, ''';') AS stmt
    FROM Role
  UNION ALL
    SELECT 2, MysqlRole, '',
           CONCAT('REVOKE ALL PRIVILEGES, GRANT OPTION FROM ''', MysqlRole, ''';')
    FROM Role
  UNION ALL
    SELECT 3, r.MysqlRole, a.AssetName,
           CONCAT('GRANT ',
                  GROUP_CONCAT(e.Permission
                               ORDER BY FIELD(e.Permission, 'SELECT', 'INSERT', 'UPDATE')
                               SEPARATOR ', '),
                  ' ON volunteer_db.', a.AssetName, ' TO ''', r.MysqlRole, ''';')
    FROM RoleEntitlement e
    JOIN Role  r ON r.RoleName  = e.StaffRole
    JOIN Asset a ON a.AssetName = e.AssetName
    WHERE a.AssetType IN ('TABLE', 'VIEW')
    GROUP BY r.MysqlRole, a.AssetName
  UNION ALL
    SELECT 3, r.MysqlRole, a.AssetName,
           CONCAT('GRANT EXECUTE ON PROCEDURE volunteer_db.', a.AssetName,
                  ' TO ''', r.MysqlRole, ''';')
    FROM RoleEntitlement e
    JOIN Role  r ON r.RoleName  = e.StaffRole
    JOIN Asset a ON a.AssetName = e.AssetName
    WHERE a.AssetType = 'PROCEDURE' AND e.Permission = 'EXECUTE'
) AS t
ORDER BY ord, role_name, asset_name;