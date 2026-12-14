DROP PROCEDURE IF EXISTS GuiSession;
DROP PROCEDURE IF EXISTS GuiSaveRecord;
DELIMITER $$
CREATE DEFINER='volunteer_proc'@'localhost' PROCEDURE GuiSession()
SQL SECURITY DEFINER COMMENT 'schema_version=2; gui=1'
BEGIN
 DECLARE v_staff INT DEFAULT NULL;
 DECLARE v_role VARCHAR(20) DEFAULT NULL;
 SELECT StaffID,StaffRole INTO v_staff,v_role FROM StaffMember
 WHERE DbUsername COLLATE utf8mb4_bin=SUBSTRING_INDEX(USER(),'@',1);
 IF v_staff IS NULL THEN
   SIGNAL SQLSTATE '45400' SET MESSAGE_TEXT='Forbidden: no staff record matches this login';
 END IF;
 SELECT s.StaffID,s.StaffName,s.StaffRole,s.DbUsername,r.MysqlRole,USER() AS DatabaseActor
 FROM StaffMember s JOIN Role r ON r.RoleName=s.StaffRole WHERE s.StaffID=v_staff;
 SELECT AssetName,Permission,Scope FROM RoleEntitlement WHERE StaffRole=v_role;
 SELECT ge.* FROM GuiEntity ge JOIN RoleEntitlement re ON re.AssetName=ge.EntityName
 WHERE re.StaffRole=v_role AND re.Permission='SELECT' ORDER BY ge.DisplayOrder;
 SELECT gf.* FROM GuiField gf JOIN RoleEntitlement re ON re.AssetName=gf.EntityName
 WHERE re.StaffRole=v_role AND re.Permission='SELECT' ORDER BY gf.EntityName,gf.DisplayOrder;
 SELECT * FROM AssignmentStatus ORDER BY StatusName;
 SELECT * FROM AssignmentTransition WHERE StaffRole=v_role ORDER BY FromStatus,ToStatus;
END$$

-- All web writes to maintenance tables use this guarded procedure. No arbitrary
-- table/column name supplied by the browser is interpolated without metadata checks.
CREATE DEFINER='volunteer_proc'@'localhost' PROCEDURE GuiSaveRecord(
 IN p_entity VARCHAR(64), IN p_key JSON, IN p_values JSON
)
SQL SECURITY DEFINER COMMENT 'schema_version=2; gui=1'
BEGIN
 DECLARE v_role VARCHAR(20) DEFAULT NULL;
 DECLARE v_staff INT DEFAULT NULL;
 DECLARE v_permission VARCHAR(10);
 DECLARE v_allowed INT DEFAULT 0;
 DECLARE v_count INT DEFAULT 0;
 DECLARE v_keys INT DEFAULT 0;
 DECLARE v_columns TEXT;
 DECLARE v_expr LONGTEXT;
 DECLARE v_where TEXT;
 DECLARE v_sql LONGTEXT;
 DECLARE v_state CHAR(5);
 DECLARE v_errno INT;
 DECLARE v_message VARCHAR(1024);
 DECLARE v_request CHAR(36) DEFAULT (UUID());
 DECLARE v_prepared BOOLEAN DEFAULT FALSE;
 DECLARE EXIT HANDLER FOR SQLEXCEPTION
 BEGIN
   GET DIAGNOSTICS CONDITION 1 v_state=RETURNED_SQLSTATE,v_errno=MYSQL_ERRNO,v_message=MESSAGE_TEXT;
   IF v_prepared THEN DEALLOCATE PREPARE gui_stmt; END IF;
   ROLLBACK;
   CALL RecordRejectedAttempt(v_request,'GuiSaveRecord',COALESCE(p_entity,'unknown'),
       COALESCE(CAST(p_key AS CHAR),'{}'),v_state,v_errno,v_message,COALESCE(p_values,JSON_OBJECT()));
   SET @audit_request_id=NULL;
   RESIGNAL;
 END;
 SET SESSION group_concat_max_len=65535;
 SET @audit_request_id=v_request;
 IF JSON_TYPE(p_key)<>'OBJECT' OR JSON_TYPE(p_values)<>'OBJECT' OR p_key IS NULL OR p_values IS NULL THEN
   SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT='Invalid: keys and values must be JSON objects';
 END IF;
 SELECT StaffID,StaffRole INTO v_staff,v_role FROM StaffMember
 WHERE DbUsername COLLATE utf8mb4_bin=SUBSTRING_INDEX(USER(),'@',1);
 SET v_permission=IF(JSON_LENGTH(p_key)=0,'INSERT','UPDATE');
 SELECT COUNT(*) INTO v_allowed FROM GuiEntity e JOIN RoleEntitlement re ON re.AssetName=e.EntityName
 WHERE e.EntityName=p_entity AND re.StaffRole=v_role AND re.Permission=v_permission
 AND ((v_permission='INSERT' AND e.AllowCreate) OR (v_permission='UPDATE' AND e.AllowUpdate));
 IF v_staff IS NULL OR v_allowed<>1 OR p_entity NOT REGEXP '^[A-Za-z][A-Za-z0-9_]*$' THEN
   SIGNAL SQLSTATE '45400' SET MESSAGE_TEXT='Forbidden: this action is not allowed for your role';
 END IF;
 SELECT COUNT(*) INTO v_count FROM JSON_TABLE(JSON_KEYS(p_values),'$[*]' COLUMNS(k VARCHAR(64) PATH '$')) j
 LEFT JOIN GuiField f ON f.EntityName=p_entity AND f.FieldName=j.k
 WHERE f.FieldName IS NULL OR NOT f.IsWritable OR f.IsGenerated OR (v_permission='UPDATE' AND f.IsKey);
 IF v_count>0 OR JSON_LENGTH(p_values)=0 THEN
   SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT='Invalid: unknown, protected, or missing fields';
 END IF;
 IF v_permission='INSERT' THEN
   SELECT COUNT(*) INTO v_count FROM GuiField f WHERE f.EntityName=p_entity AND f.IsRequired AND NOT f.IsGenerated
   AND (NOT JSON_CONTAINS_PATH(p_values,'one',CONCAT('$.',f.FieldName))
        OR JSON_TYPE(JSON_EXTRACT(p_values,CONCAT('$.',f.FieldName)))='NULL');
   IF v_count>0 THEN SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT='Invalid: required fields are missing'; END IF;
 ELSE
   SELECT COUNT(*) INTO v_keys FROM GuiField WHERE EntityName=p_entity AND IsKey;
   SELECT COUNT(*) INTO v_count FROM JSON_TABLE(JSON_KEYS(p_key),'$[*]' COLUMNS(k VARCHAR(64) PATH '$')) j
   JOIN GuiField f ON f.EntityName=p_entity AND f.FieldName=j.k AND f.IsKey;
   IF v_count<>v_keys OR JSON_LENGTH(p_key)<>v_keys THEN
     SIGNAL SQLSTATE '45100' SET MESSAGE_TEXT='Invalid: the complete primary key is required';
   END IF;
 END IF;
 SET @gui_values=p_values;
 SET @gui_key=p_key;
 -- Expressions read values from bound JSON, never embed user values as SQL text.
 SELECT GROUP_CONCAT(CONCAT('`',f.FieldName,'`') ORDER BY f.DisplayOrder),
        GROUP_CONCAT(CONCAT(IF(v_permission='UPDATE',CONCAT('`',f.FieldName,'`='),''),
          'CASE WHEN JSON_TYPE(JSON_EXTRACT(@gui_values,',QUOTE(CONCAT('$.',f.FieldName)),
          '))=''NULL'' THEN NULL WHEN JSON_TYPE(JSON_EXTRACT(@gui_values,',QUOTE(CONCAT('$.',f.FieldName)),
          '))=''BOOLEAN'' THEN JSON_EXTRACT(@gui_values,',QUOTE(CONCAT('$.',f.FieldName)),
          ')=CAST(''true'' AS JSON) ELSE JSON_UNQUOTE(JSON_EXTRACT(@gui_values,',QUOTE(CONCAT('$.',f.FieldName)),
          ')) END') ORDER BY f.DisplayOrder SEPARATOR ',')
 INTO v_columns,v_expr FROM GuiField f WHERE f.EntityName=p_entity
 AND JSON_CONTAINS_PATH(p_values,'one',CONCAT('$.',f.FieldName));
 SELECT GROUP_CONCAT(CONCAT('`',f.FieldName,'`=JSON_UNQUOTE(JSON_EXTRACT(@gui_key,',
          QUOTE(CONCAT('$.',f.FieldName)),'))') ORDER BY f.DisplayOrder SEPARATOR ' AND ')
 INTO v_where FROM GuiField f WHERE f.EntityName=p_entity AND f.IsKey;
 IF v_permission='INSERT' THEN
   SET v_sql=CONCAT('INSERT INTO `',p_entity,'` (',v_columns,') VALUES (',v_expr,')');
 ELSE
   SET v_sql=CONCAT('UPDATE `',p_entity,'` SET ',v_expr,' WHERE ',v_where);
 END IF;
 START TRANSACTION;
 SET @gui_sql=v_sql;
 PREPARE gui_stmt FROM @gui_sql;
 SET v_prepared=TRUE;
 EXECUTE gui_stmt;
 SET v_count=ROW_COUNT();
 DEALLOCATE PREPARE gui_stmt;
 SET v_prepared=FALSE;
 COMMIT;
 SET @audit_request_id=NULL;
 SELECT v_permission AS Action,v_count AS AffectedRows,LAST_INSERT_ID() AS InsertId;
END$$
DELIMITER ;
