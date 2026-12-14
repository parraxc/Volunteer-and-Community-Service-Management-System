-- Additive GUI extension for latest main/v2.0; safe to install on an existing ODS.
-- Schema definitions come from information_schema, domains from existing metadata.
CREATE TABLE IF NOT EXISTS GuiEntity (
    EntityName VARCHAR(64) PRIMARY KEY,
    Label VARCHAR(80) NOT NULL,
    Description VARCHAR(200) NOT NULL,
    DisplayOrder INT NOT NULL,
    AllowCreate BOOLEAN NOT NULL DEFAULT TRUE,
    AllowUpdate BOOLEAN NOT NULL DEFAULT TRUE
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS GuiField (
    EntityName VARCHAR(64) NOT NULL,
    FieldName VARCHAR(64) NOT NULL,
    Label VARCHAR(100) NOT NULL,
    InputType VARCHAR(30) NOT NULL,
    IsRequired BOOLEAN NOT NULL,
    IsKey BOOLEAN NOT NULL,
    IsGenerated BOOLEAN NOT NULL,
    IsWritable BOOLEAN NOT NULL,
    MaxLength INT NULL,
    DomainName VARCHAR(40) NULL,
    LookupEntity VARCHAR(64) NULL,
    DisplayOrder INT NOT NULL,
    MinValue DECIMAL(12,2) NULL,
    PRIMARY KEY(EntityName,FieldName),
    FOREIGN KEY(EntityName) REFERENCES GuiEntity(EntityName)
) ENGINE=InnoDB;
INSERT INTO GuiEntity VALUES
 ('Volunteer','Volunteers','Contact details and background clearance',10,TRUE,TRUE),
 ('Event','Events','Events and their assigned coordinators',20,TRUE,TRUE),
 ('Shift','Shifts','Scheduled work, capacity, and event roles',30,TRUE,TRUE),
 ('VolunteerShift','Assignments','Scheduling, attendance, and approval',40,FALSE,FALSE),
 ('VolunteerHours','Approved hours','Finalized service hours',50,FALSE,FALSE),
 ('Skill','Skills','Reusable volunteer skill definitions',60,TRUE,TRUE),
 ('VolunteerSkill','Volunteer skills','Skills held by individual volunteers',70,TRUE,FALSE),
 ('StaffMember','Staff','Staff records mapped to existing database logins',80,TRUE,TRUE),
 ('IndicatorValue','Reference values','Add or retire codes without changing application code',90,TRUE,TRUE)
ON DUPLICATE KEY UPDATE Label=VALUES(Label),Description=VALUES(Description),DisplayOrder=VALUES(DisplayOrder);
INSERT INTO GuiField
SELECT c.TABLE_NAME,c.COLUMN_NAME,c.COLUMN_NAME,
 CASE WHEN c.DATA_TYPE IN ('datetime','timestamp') THEN 'datetime-local'
      WHEN c.DATA_TYPE='date' THEN 'date'
      WHEN c.COLUMN_NAME IN ('BackgroundCheck','IsActive') THEN 'checkbox'
      WHEN c.DATA_TYPE IN ('int','bigint','smallint','tinyint','decimal') THEN 'number'
      WHEN c.COLUMN_NAME LIKE '%Email' THEN 'email' ELSE 'text' END,
 c.IS_NULLABLE='NO',c.COLUMN_KEY='PRI',c.EXTRA LIKE '%auto_increment%',
 c.COLUMN_NAME NOT IN ('ApprovedBy','ApprovedAt','HoursWorked'),
 c.CHARACTER_MAXIMUM_LENGTH,
 CASE c.COLUMN_NAME WHEN 'StatusName' THEN 'ASSIGNMENT_STATUS' WHEN 'StaffRole' THEN 'STAFF_ROLE'
      WHEN 'SkillCode' THEN 'SKILL' ELSE b.IndicatorName END,
 CASE c.COLUMN_NAME WHEN 'VolunteerID' THEN 'Volunteer' WHEN 'ShiftID' THEN 'Shift'
      WHEN 'EventID' THEN 'Event' WHEN 'CoordinatorID' THEN 'StaffMember' ELSE NULL END,
 c.ORDINAL_POSITION,CASE WHEN c.COLUMN_NAME='Capacity' THEN 1 ELSE NULL END
FROM information_schema.COLUMNS c JOIN GuiEntity e ON e.EntityName=c.TABLE_NAME
LEFT JOIN IndicatorBinding b ON b.TableName=c.TABLE_NAME AND b.ColumnName=c.COLUMN_NAME
WHERE c.TABLE_SCHEMA=DATABASE()
ON DUPLICATE KEY UPDATE InputType=VALUES(InputType),IsRequired=VALUES(IsRequired),IsKey=VALUES(IsKey),
 IsGenerated=VALUES(IsGenerated),IsWritable=VALUES(IsWritable),MaxLength=VALUES(MaxLength),
 DomainName=VALUES(DomainName),LookupEntity=VALUES(LookupEntity),MinValue=VALUES(MinValue);
-- Friendly labels are metadata; the renderer contains no per-entity forms.
UPDATE GuiField SET Label=CASE FieldName
 WHEN 'VolunteerID' THEN 'Volunteer' WHEN 'ShiftID' THEN 'Shift' WHEN 'EventID' THEN 'Event'
 WHEN 'CoordinatorID' THEN 'Event coordinator' WHEN 'VolunteerName' THEN 'Full name'
 WHEN 'VolunteerPhoneNumber' THEN 'Phone number' WHEN 'VolunteerEmail' THEN 'Email address'
 WHEN 'BackgroundCheck' THEN 'Background check verified' WHEN 'StartDateTime' THEN 'Starts at'
 WHEN 'EndDateTime' THEN 'Ends at' WHEN 'CheckInTime' THEN 'Check-in time'
 WHEN 'CheckOutTime' THEN 'Check-out time' WHEN 'StatusName' THEN 'Status'
 WHEN 'DbUsername' THEN 'Database login' WHEN 'StaffRole' THEN 'Staff role'
 WHEN 'IndicatorName' THEN 'Reference list' WHEN 'ValueCode' THEN 'Code'
 WHEN 'DisplayOrder' THEN 'Display order' WHEN 'IsActive' THEN 'Active'
 ELSE FieldName END;

UPDATE GuiEntity SET AllowUpdate=FALSE WHERE EntityName='VolunteerSkill';
