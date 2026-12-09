-- Register read interfaces in the existing data-driven entitlement system.
-- This runs BEFORE scripts/generate_roles.sh, so the grants stay reproducible.
INSERT INTO Asset (AssetName,AssetType) VALUES
    ('v_AuditTrail','VIEW'),('AuditRejectedAttempt','TABLE')
ON DUPLICATE KEY UPDATE AssetType=VALUES(AssetType);
INSERT INTO RoleEntitlement (StaffRole,AssetName,Permission,Scope) VALUES
    ('Manager','v_AuditTrail','SELECT','ALL'),
    ('Manager','AuditRejectedAttempt','SELECT','ALL')
ON DUPLICATE KEY UPDATE Scope=VALUES(Scope);
