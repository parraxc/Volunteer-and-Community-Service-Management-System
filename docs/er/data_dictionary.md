# Data dictionary

Generated from the live schema `volunteer_db` (MySQL 26.7.0) by `docs/er/generate_dictionary.py`. Do not edit by hand: change the build SQL and generate again.

## 1. Operational and configuration tables

### ASSET

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AssetName | varchar(64) | no | — | PK |  |
| AssetType | enum('TABLE','PROCEDURE','VIEW') | no | — |  |  |

### AssignmentStatus

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| StatusName | varchar(40) | no | — | PK |  |
| HoldSeat | tinyint(1) | no | — |  |  |
| IsInitial | tinyint(1) | no | — |  |  |
| ExpectsCheckIn | tinyint(1) | no | — |  |  |
| ExpectsCheckOut | tinyint(1) | no | — |  |  |
| RequiresFullShift | tinyint(1) | no | — |  |  |
| SetByEvent | enum('CHECK_IN','CHECK_OUT') | yes | — | UQ |  |

Checks: `chk_status_action`: ((`SetByEvent` is null) or ((`SetByEvent` = _utf8mb4\\'CHECK_IN\\') and (`ExpectsCheckIn` = true) and (`ExpectsCheckOut` = false)) or ((`SetByEvent` = _utf8mb4\\'CHECK_OUT\\') and (`ExpectsCheckIn` = true) and (`ExpectsCheckOut` = true)))

Indexes: `SetByEvent` (unique SetByEvent)

### AssignmentTransition

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| FromStatus | varchar(40) | no | — | PK FK → AssignmentStatus.StatusName |  |
| ToStatus | varchar(40) | no | — | PK FK → AssignmentStatus.StatusName |  |
| StaffRole | varchar(20) | no | — | PK FK → Role.RoleName |  |

Indexes: `StaffRole` (StaffRole); `ToStatus` (ToStatus)

### AuditRejectedAttempt

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AttemptID | bigint unsigned | no | — | PK | auto_increment |
| RequestID | char(36) | no | — |  |  |
| AttemptedAt | datetime(6) | no | — |  |  |
| SystemActor | varchar(288) | no | — |  |  |
| StaffID | int | yes | — |  |  |
| HumanActor | varchar(32) | yes | — |  |  |
| ActionName | varchar(64) | no | — |  |  |
| EntityName | varchar(64) | no | — |  |  |
| RecordKey | varchar(1000) | no | — |  |  |
| ReturnedSQLState | char(5) | no | — |  |  |
| MysqlErrno | int | no | — |  |  |
| ErrorMessage | varchar(1024) | no | — |  |  |
| AttemptedValues | json | no | — |  |  |

Indexes: `AuditRejectedKey` (EntityName,RecordKey,AttemptedAt,AttemptID); `AuditRejectedRequest` (RequestID)

### Event

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| EventID | int | no | — | PK | auto_increment |
| EventName | varchar(150) | no | — |  |  |
| EventDate | date | no | — |  |  |
| CoordinatorID | int | no | — | FK → StaffMember.StaffID |  |

Indexes: `CoordinatorID` (CoordinatorID)

### Indicator

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| IndicatorName | varchar(40) | no | — | PK |  |
| Description | varchar(100) | no | — |  |  |

### IndicatorBinding

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| TableName | varchar(64) | no | — | PK |  |
| ColumnName | varchar(64) | no | — | PK |  |
| IndicatorName | varchar(40) | no | — | FK → Indicator.IndicatorName |  |

Indexes: `IndicatorName` (IndicatorName)

### IndicatorValue

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| IndicatorName | varchar(40) | no | — | PK FK → Indicator.IndicatorName |  |
| ValueCode | varchar(40) | no | — | PK |  |
| Description | varchar(100) | no | — |  |  |
| DisplayOrder | int | no | — |  |  |
| IsActive | tinyint(1) | no | 1 |  |  |

### Role

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| RoleName | varchar(20) | no | — | PK |  |
| MysqlROle | varchar(32) | no | — | UQ |  |

Indexes: `MysqlROle` (unique MysqlROle)

### RoleEntitlement

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| StaffRole | varchar(20) | no | — | PK FK → Role.RoleName |  |
| AssetName | varchar(64) | no | — | PK FK → ASSET.AssetName |  |
| Permission | enum('SELECT','INSERT','UPDATE','EXECUTE') | no | — | PK |  |
| Scope | enum('ALL','OWN_EVENTS') | no | ALL |  |  |

Indexes: `AssetName` (AssetName)

### SchemaVersion

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| Version | int | no | — | PK |  |
| Description | varchar(200) | no | — |  |  |
| AppliedAt | datetime(6) | no | CURRENT_TIMESTAMP(6) |  | DEFAULT_GENERATED |
| GitCommit | char(40) | yes | — |  |  |
| Checksum | char(64) | yes | — |  |  |

### Shift

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| ShiftID | int | no | — | PK | auto_increment |
| EventID | int | no | — | FK → Event.EventID |  |
| ShiftRole | varchar(100) | no | — |  |  |
| Capacity | int | no | — |  |  |
| StartDateTime | datetime | no | — |  |  |
| EndDateTime | datetime | no | — |  |  |

Checks: `chk_shift_capacity`: (`Capacity` > 0); `chk_shift_times`: (`EndDateTime` > `StartDateTime`)

Indexes: `EventID` (EventID)

### Skill

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| SkillCode | int | no | — | PK | auto_increment |
| SkillName | varchar(50) | no | — | UQ |  |
| SkillDescription | varchar(100) | no | — |  |  |

Indexes: `SkillName` (unique SkillName)

### StaffMember

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| StaffID | int | no | — | PK | auto_increment |
| StaffName | varchar(100) | no | — |  |  |
| StaffRole | varchar(20) | no | — | FK → Role.RoleName |  |
| DbUsername | varchar(32) | no | — | UQ |  |

Indexes: `DbUsername` (unique DbUsername); `StaffRole` (StaffRole)

### Volunteer

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| VolunteerID | int | no | — | PK | auto_increment |
| VolunteerName | varchar(100) | no | — |  |  |
| VolunteerPhoneNumber | varchar(25) | no | — |  |  |
| VolunteerEmail | varchar(100) | no | — |  |  |
| BackgroundCheck | tinyint(1) | no | 0 |  |  |

### VolunteerHours

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| VolunteerID | int | no | — | PK FK → VolunteerShift.VolunteerID |  |
| ShiftID | int | no | — | PK FK → VolunteerShift.ShiftID |  |
| HoursWorked | decimal(8,2) | no | — |  |  |

Checks: `chk_vhours`: (`HoursWorked` > 0)

### VolunteerShift

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| VolunteerID | int | no | — | PK FK → Volunteer.VolunteerID |  |
| ShiftID | int | no | — | PK FK → Shift.ShiftID |  |
| StatusName | varchar(40) | no | Scheduled | FK → AssignmentStatus.StatusName |  |
| CheckInTime | datetime | yes | — |  |  |
| CheckOutTime | datetime | yes | — |  |  |
| ApprovedBy | int | yes | — | FK → StaffMember.StaffID |  |
| ApprovedAt | datetime(6) | yes | — |  |  |

Checks: `chk_vshift_approval`: (((`ApprovedBy` is null) and (`ApprovedAt` is null)) or ((`ApprovedBy` is not null) and (`ApprovedAt` is not null) and (`StatusName` = _utf8mb4\\'Completed\\'))); `chk_vshift_checkout`: (`CheckOutTime` > `CheckInTime`)

Indexes: `ApprovedBy` (ApprovedBy); `ix_vs_checkin_out` (CheckInTime,CheckOutTime); `ShiftID` (ShiftID); `StatusName` (StatusName)

### VolunteerSkill

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| VolunteerID | int | no | — | PK FK → Volunteer.VolunteerID |  |
| SkillCode | int | no | — | PK FK → Skill.SkillCode |  |

Indexes: `SkillCode` (SkillCode)

## 2. History tables (generated by `audit/generate_history.py`)

### ASSETHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| AssetName | varchar(64) | yes | — |  |  |
| AssetType | enum('TABLE','PROCEDURE','VIEW') | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### AssignmentStatusHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| StatusName | varchar(40) | yes | — |  |  |
| HoldSeat | tinyint(1) | yes | — |  |  |
| IsInitial | tinyint(1) | yes | — |  |  |
| ExpectsCheckIn | tinyint(1) | yes | — |  |  |
| ExpectsCheckOut | tinyint(1) | yes | — |  |  |
| RequiresFullShift | tinyint(1) | yes | — |  |  |
| SetByEvent | enum('CHECK_IN','CHECK_OUT') | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### AssignmentTransitionHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| FromStatus | varchar(40) | yes | — |  |  |
| ToStatus | varchar(40) | yes | — |  |  |
| StaffRole | varchar(20) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### EventHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| EventID | int | yes | — |  |  |
| EventName | varchar(150) | yes | — |  |  |
| EventDate | date | yes | — |  |  |
| CoordinatorID | int | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### IndicatorBindingHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| TableName | varchar(64) | yes | — |  |  |
| ColumnName | varchar(64) | yes | — |  |  |
| IndicatorName | varchar(40) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### IndicatorHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| IndicatorName | varchar(40) | yes | — |  |  |
| Description | varchar(100) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### IndicatorValueHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| IndicatorName | varchar(40) | yes | — |  |  |
| ValueCode | varchar(40) | yes | — |  |  |
| Description | varchar(100) | yes | — |  |  |
| DisplayOrder | int | yes | — |  |  |
| IsActive | tinyint(1) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### RoleEntitlementHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| StaffRole | varchar(20) | yes | — |  |  |
| AssetName | varchar(64) | yes | — |  |  |
| Permission | enum('SELECT','INSERT','UPDATE','EXECUTE') | yes | — |  |  |
| Scope | enum('ALL','OWN_EVENTS') | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### RoleHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| RoleName | varchar(20) | yes | — |  |  |
| MysqlROle | varchar(32) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### ShiftHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| ShiftID | int | yes | — |  |  |
| EventID | int | yes | — |  |  |
| ShiftRole | varchar(100) | yes | — |  |  |
| Capacity | int | yes | — |  |  |
| StartDateTime | datetime | yes | — |  |  |
| EndDateTime | datetime | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### SkillHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| SkillCode | int | yes | — |  |  |
| SkillName | varchar(50) | yes | — |  |  |
| SkillDescription | varchar(100) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### StaffMemberHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| StaffID | int | yes | — |  |  |
| StaffName | varchar(100) | yes | — |  |  |
| StaffRole | varchar(20) | yes | — |  |  |
| DbUsername | varchar(32) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### VolunteerHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| VolunteerID | int | yes | — |  |  |
| VolunteerName | varchar(100) | yes | — |  |  |
| VolunteerPhoneNumber | varchar(25) | yes | — |  |  |
| VolunteerEmail | varchar(100) | yes | — |  |  |
| BackgroundCheck | tinyint(1) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### VolunteerHoursHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| VolunteerID | int | yes | — |  |  |
| ShiftID | int | yes | — |  |  |
| HoursWorked | decimal(8,2) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### VolunteerShiftHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| VolunteerID | int | yes | — |  |  |
| ShiftID | int | yes | — |  |  |
| StatusName | varchar(40) | yes | — |  |  |
| CheckInTime | datetime | yes | — |  |  |
| CheckOutTime | datetime | yes | — |  |  |
| ApprovedBy | int | yes | — |  |  |
| ApprovedAt | datetime(6) | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

### VolunteerSkillHistory

| Column | Type | Null | Default | Key | Notes |
|---|---|---|---|---|---|
| AuditVersionId | bigint unsigned | no | — | PK | auto_increment |
| AuditOperation | varchar(10) | no | — |  |  |
| AuditValidFrom | datetime(6) | no | — |  |  |
| AuditRequestId | char(36) | no | — |  |  |
| AuditSystemActor | varchar(288) | no | — |  |  |
| AuditStaffId | int | yes | — |  |  |
| AuditHumanActor | varchar(32) | yes | — |  |  |
| AuditRecordKey | varchar(1000) | no | — |  |  |
| AuditBefore | json | yes | — |  |  |
| AuditAfter | json | yes | — |  |  |
| VolunteerID | int | yes | — |  |  |
| SkillCode | int | yes | — |  |  |

Indexes: `AuditKeyTime` (AuditRecordKey,AuditValidFrom,AuditVersionId)

## 3. Foreign keys

| Table | Column | References | On delete | On update |
|---|---|---|---|---|
| AssignmentTransition | FromStatus | AssignmentStatus.StatusName | NO ACTION | NO ACTION |
| AssignmentTransition | ToStatus | AssignmentStatus.StatusName | NO ACTION | NO ACTION |
| AssignmentTransition | StaffRole | Role.RoleName | NO ACTION | NO ACTION |
| Event | CoordinatorID | StaffMember.StaffID | NO ACTION | NO ACTION |
| IndicatorBinding | IndicatorName | Indicator.IndicatorName | NO ACTION | NO ACTION |
| IndicatorValue | IndicatorName | Indicator.IndicatorName | NO ACTION | NO ACTION |
| RoleEntitlement | StaffRole | Role.RoleName | NO ACTION | NO ACTION |
| RoleEntitlement | AssetName | ASSET.AssetName | NO ACTION | NO ACTION |
| Shift | EventID | Event.EventID | NO ACTION | NO ACTION |
| StaffMember | StaffRole | Role.RoleName | NO ACTION | NO ACTION |
| VolunteerHours | VolunteerID | VolunteerShift.VolunteerID | NO ACTION | NO ACTION |
| VolunteerHours | ShiftID | VolunteerShift.ShiftID | NO ACTION | NO ACTION |
| VolunteerShift | VolunteerID | Volunteer.VolunteerID | NO ACTION | NO ACTION |
| VolunteerShift | ShiftID | Shift.ShiftID | NO ACTION | NO ACTION |
| VolunteerShift | ApprovedBy | StaffMember.StaffID | NO ACTION | NO ACTION |
| VolunteerShift | StatusName | AssignmentStatus.StatusName | NO ACTION | NO ACTION |
| VolunteerSkill | VolunteerID | Volunteer.VolunteerID | NO ACTION | NO ACTION |
| VolunteerSkill | SkillCode | Skill.SkillCode | NO ACTION | NO ACTION |

## 4. Views

- assettimeline
- assignmentstatustimeline
- assignmenttransitiontimeline
- eventtimeline
- indicatorbindingtimeline
- indicatortimeline
- indicatorvaluetimeline
- roleentitlementtimeline
- roletimeline
- shifttimeline
- skilltimeline
- staffmembertimeline
- v_audittrail
- v_IndicatorValues
- v_RoleEntitlements
- v_ShiftDecoded
- volunteerhourstimeline
- volunteershifttimeline
- volunteerskilltimeline
- volunteertimeline

## 5. Routines

| Name | Type | Runs as |
|---|---|---|
| fn_indicator_check | function | definer |
| ApproveHours | procedure | definer |
| RecordRejectedAttempt | procedure | definer |
| SaveAssignment | procedure | definer |

## 6. Triggers

| Trigger | Table | Timing | Event |
|---|---|---|---|
| ah_ASSET_insert_capture | ASSET | after | insert |
| ah_ASSET_update_capture | ASSET | after | update |
| ah_ASSET_delete_capture | ASSET | after | delete |
| ah_ASSET_update | ASSETHistory | before | update |
| ah_ASSET_delete | ASSETHistory | before | delete |
| ah_AssignmentStatus_insert_capture | AssignmentStatus | after | insert |
| ah_AssignmentStatus_update_capture | AssignmentStatus | after | update |
| ah_AssignmentStatus_delete_capture | AssignmentStatus | after | delete |
| ah_AssignmentStatus_update | AssignmentStatusHistory | before | update |
| ah_AssignmentStatus_delete | AssignmentStatusHistory | before | delete |
| ah_AssignmentTransition_insert_capture | AssignmentTransition | after | insert |
| ah_AssignmentTransition_update_capture | AssignmentTransition | after | update |
| ah_AssignmentTransition_delete_capture | AssignmentTransition | after | delete |
| ah_AssignmentTransition_update | AssignmentTransitionHistory | before | update |
| ah_AssignmentTransition_delete | AssignmentTransitionHistory | before | delete |
| audit_rejected_no_update | AuditRejectedAttempt | before | update |
| audit_rejected_no_delete | AuditRejectedAttempt | before | delete |
| Event_before_insert | Event | before | insert |
| Event_before_update | Event | before | update |
| ah_Event_insert_capture | Event | after | insert |
| ah_Event_update_capture | Event | after | update |
| ah_Event_delete_capture | Event | after | delete |
| ah_Event_update | EventHistory | before | update |
| ah_Event_delete | EventHistory | before | delete |
| ah_Indicator_insert_capture | Indicator | after | insert |
| ah_Indicator_update_capture | Indicator | after | update |
| ah_Indicator_delete_capture | Indicator | after | delete |
| ah_IndicatorBinding_insert_capture | IndicatorBinding | after | insert |
| ah_IndicatorBinding_update_capture | IndicatorBinding | after | update |
| ah_IndicatorBinding_delete_capture | IndicatorBinding | after | delete |
| ah_IndicatorBinding_update | IndicatorBindingHistory | before | update |
| ah_IndicatorBinding_delete | IndicatorBindingHistory | before | delete |
| ah_Indicator_update | IndicatorHistory | before | update |
| ah_Indicator_delete | IndicatorHistory | before | delete |
| IndicatorValue_before_update | IndicatorValue | before | update |
| IndicatorValue_before_delete | IndicatorValue | before | delete |
| ah_IndicatorValue_insert_capture | IndicatorValue | after | insert |
| ah_IndicatorValue_update_capture | IndicatorValue | after | update |
| ah_IndicatorValue_delete_capture | IndicatorValue | after | delete |
| ah_IndicatorValue_update | IndicatorValueHistory | before | update |
| ah_IndicatorValue_delete | IndicatorValueHistory | before | delete |
| ah_Role_insert_capture | Role | after | insert |
| ah_Role_update_capture | Role | after | update |
| ah_Role_delete_capture | Role | after | delete |
| ah_RoleEntitlement_insert_capture | RoleEntitlement | after | insert |
| ah_RoleEntitlement_update_capture | RoleEntitlement | after | update |
| ah_RoleEntitlement_delete_capture | RoleEntitlement | after | delete |
| ah_RoleEntitlement_update | RoleEntitlementHistory | before | update |
| ah_RoleEntitlement_delete | RoleEntitlementHistory | before | delete |
| ah_Role_update | RoleHistory | before | update |
| ah_Role_delete | RoleHistory | before | delete |
| Shift_before_insert | Shift | before | insert |
| Shift_before_update | Shift | before | update |
| ah_Shift_insert_capture | Shift | after | insert |
| ah_Shift_update_capture | Shift | after | update |
| ah_Shift_delete_capture | Shift | after | delete |
| ah_Shift_update | ShiftHistory | before | update |
| ah_Shift_delete | ShiftHistory | before | delete |
| ah_Skill_insert_capture | Skill | after | insert |
| ah_Skill_update_capture | Skill | after | update |
| ah_Skill_delete_capture | Skill | after | delete |
| ah_Skill_update | SkillHistory | before | update |
| ah_Skill_delete | SkillHistory | before | delete |
| staffmember_before_update | StaffMember | before | update |
| ah_StaffMember_insert_capture | StaffMember | after | insert |
| ah_StaffMember_update_capture | StaffMember | after | update |
| ah_StaffMember_delete_capture | StaffMember | after | delete |
| ah_StaffMember_update | StaffMemberHistory | before | update |
| ah_StaffMember_delete | StaffMemberHistory | before | delete |
| ah_Volunteer_insert_capture | Volunteer | after | insert |
| ah_Volunteer_update_capture | Volunteer | after | update |
| ah_Volunteer_delete_capture | Volunteer | after | delete |
| ah_Volunteer_update | VolunteerHistory | before | update |
| ah_Volunteer_delete | VolunteerHistory | before | delete |
| prevent_volunteerhours_update | VolunteerHours | before | update |
| prevent_volunteerhours_delete | VolunteerHours | before | delete |
| ah_VolunteerHours_insert_capture | VolunteerHours | after | insert |
| ah_VolunteerHours_update_capture | VolunteerHours | after | update |
| ah_VolunteerHours_delete_capture | VolunteerHours | after | delete |
| ah_VolunteerHours_update | VolunteerHoursHistory | before | update |
| ah_VolunteerHours_delete | VolunteerHoursHistory | before | delete |
| volunteershift_before_insert | VolunteerShift | before | insert |
| volunteershift_before_update | VolunteerShift | before | update |
| volunteershift_before_delete | VolunteerShift | before | delete |
| ah_VolunteerShift_insert_capture | VolunteerShift | after | insert |
| ah_VolunteerShift_update_capture | VolunteerShift | after | update |
| ah_VolunteerShift_delete_capture | VolunteerShift | after | delete |
| ah_VolunteerShift_update | VolunteerShiftHistory | before | update |
| ah_VolunteerShift_delete | VolunteerShiftHistory | before | delete |
| ah_VolunteerSkill_insert_capture | VolunteerSkill | after | insert |
| ah_VolunteerSkill_update_capture | VolunteerSkill | after | update |
| ah_VolunteerSkill_delete_capture | VolunteerSkill | after | delete |
| ah_VolunteerSkill_update | VolunteerSkillHistory | before | update |
| ah_VolunteerSkill_delete | VolunteerSkillHistory | before | delete |
