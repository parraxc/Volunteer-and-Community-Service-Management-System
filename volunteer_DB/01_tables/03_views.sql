CREATE VIEW v_RoleEntitlements AS
SELECT e.StaffRole, r.MysqlRole, a.AssetType, e.AssetName, e.Permission, e.Scope
FROM RoleEntitlement e
JOIN Role r  ON r.RoleName  = e.StaffRole
JOIN Asset a ON a.AssetName = e.AssetName;