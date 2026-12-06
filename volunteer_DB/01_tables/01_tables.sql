CREATE TABLE Role (
    RoleName VARCHAR(20) PRIMARY KEY,
    MysqlROle VARCHAR(32) NOT NULL UNIQUE
);

CREATE TABLE ASSET(
    AssetName VARCHAR(64) PRIMARY KEY,
    AssetType ENUM ('TABLE','PROCEDURE','VIEW') NOT NULL
);

CREATE TABLE RoleEntitlement(
    StaffRole VARCHAR(20) NOT NULL,
    AssetName VARCHAR(64) NOT NULL,
    Permission ENUM('SELECT', 'INSERT','UPDATE','EXECUTE') NOT NULL,
    Scope ENUM ('ALL', 'OWN_EVENTS') NOT NULL DEFAULT 'ALL',
    PRIMARY KEY (StaffRole, AssetName, Permission),
    FOREIGN KEY (StaffRole) REFERENCES Role (RoleName),
    FOREIGN KEY (AssetName) REFERENCES Asset (AssetName)
);

CREATE TABLE StaffMember (
    StaffID INT AUTO_INCREMENT PRIMARY KEY,
    StaffName VARCHAR(100) NOT NULL,
    StaffRole VARCHAR(20) NOT NULL,
    DbUsername VARCHAR(32) COLLATE utf8mb4_bin NOT NULL UNIQUE,
    FOREIGN KEY (StaffRole) REFERENCES Role (RoleName)
);

CREATE TABLE Event (
    EventID INT AUTO_INCREMENT PRIMARY KEY,
    EventName VARCHAR(150) NOT NULL,
    EventDate DATE NOT NULL, 
    CoordinatorID INT NOT NULL,
    FOREIGN KEY (CoordinatorID) REFERENCES StaffMember (StaffID)
);

CREATE TABLE Shift(
    ShiftID INT AUTO_INCREMENT PRIMARY KEY,
    EventID INT NOT NULL,
    ShiftRole VARCHAR(100) NOT NULL,
    Capacity INT NOT NULL,
    StartDateTime DATETIME NOT NULL,
    EndDateTime DATETIME NOT NULL,
    FOREIGN KEY (EventID) REFERENCES Event(EventID),
    CONSTRAINT chk_shift_capacity 
        CHECK (Capacity > 0),
    CONSTRAINT chk_shift_times
        CHECK (EndDateTime > StartDateTime)
);

CREATE TABLE Volunteer(
    VolunteerID INT AUTO_INCREMENT PRIMARY KEY,
    VolunteerName VARCHAR(100) NOT NULL,
    VolunteerPhoneNumber VARCHAR(25) NOT NULL,
    VolunteerEmail VARCHAR(100) NOT NULL,
    BackgroundCheck BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE AssignmentStatus (
    StatusName VARCHAR(40) PRIMARY KEY,
    HoldSeat BOOLEAN NOT NULL,
    IsInitial BOOLEAN NOT NULL,
    ExpectsCheckIn BOOLEAN NOT NULL,
    ExpectsCheckOut BOOLEAN NOT NULL,
    RequiresFullShift BOOLEAN NOT NULL,
    SetByEvent ENUM('CHECK_IN','CHECK_OUT') NULL UNIQUE,

    CONSTRAINT chk_status_action CHECK(
        SetByEvent IS NULL
        OR (SetByEvent = 'CHECK_IN'  AND ExpectsCheckIn = TRUE AND ExpectsCheckOut = FALSE)
        OR (SetByEvent = 'CHECK_OUT' AND ExpectsCheckIn = TRUE AND ExpectsCheckOut = TRUE)
    )
);

CREATE TABLE AssignmentTransition(
    FromStatus VARCHAR(40) NOT NULL,
    ToStatus VARCHAR(40) NOT NULL,
    StaffRole VARCHAR(20) NOT NULL,

    PRIMARY KEY(FromStatus, ToStatus, StaffRole),
    FOREIGN KEY (FromStatus) REFERENCES AssignmentStatus(StatusName),
    FOREIGN KEY (ToStatus) REFERENCES AssignmentStatus(StatusName),
    FOREIGN KEY (StaffRole) REFERENCES Role(RoleName)
);

CREATE TABLE VolunteerShift(
    VolunteerID INT NOT NULL,
    ShiftID INT NOT NULL,
    StatusName VARCHAR(40) NOT NULL DEFAULT 'Scheduled',
    CheckInTime DATETIME NULL,
    CheckOutTime DATETIME NULL,
    ApprovedBy INT NULL,
    ApprovedAt DATETIME(6) NULL,
    PRIMARY KEY (VolunteerID, ShiftID),
    FOREIGN KEY (VolunteerID) REFERENCES Volunteer(VolunteerID),
    FOREIGN KEY (ShiftID) REFERENCES Shift(ShiftID),
    FOREIGN KEY (ApprovedBy) REFERENCES StaffMember(StaffID),
    FOREIGN KEY (StatusName) REFERENCES AssignmentStatus (StatusName),

    CONSTRAINT chk_vshift_checkout CHECK (CheckOutTime > CheckInTime),
    CONSTRAINT chk_vshift_approval CHECK
    ((ApprovedBy IS NULL AND ApprovedAt IS NULL)
        OR (ApprovedBy IS NOT NULL AND ApprovedAt IS NOT NULL AND StatusName = 'Completed')) 
); 

CREATE TABLE VolunteerHours(
    VolunteerID INT NOT NULL,
    ShiftID INT NOT NULL,
    HoursWorked DECIMAL(8,2) NOT NULL,
    PRIMARY KEY (VolunteerID, ShiftID),
    CONSTRAINT fk_hours_assignment FOREIGN KEY (VolunteerID, ShiftID)
        REFERENCES VolunteerShift (VolunteerID, ShiftID),
    CONSTRAINT chk_vhours CHECK (HoursWorked > 0)
);

CREATE TABLE Skill(
    SkillCode INT AUTO_INCREMENT PRIMARY KEY,
    SkillName VARCHAR(50) NOT NULL UNIQUE, 
    SkillDescription VARCHAR(100) NOT NULL
);

CREATE TABLE VolunteerSkill(
    VolunteerID INT NOT NULL, 
    SkillCode INT NOT NULL,
    PRIMARY KEY(VolunteerID, SkillCode),
    FOREIGN KEY (VolunteerID) REFERENCES Volunteer(VolunteerID),
    FOREIGN KEY (SkillCode) REFERENCES Skill(SkillCode)
);

CREATE TABLE Indicator (
    IndicatorName VARCHAR(40) PRIMARY KEY,
    Description   VARCHAR(100) NOT NULL
);

CREATE TABLE IndicatorValue (
    IndicatorName VARCHAR(40)  NOT NULL,
    ValueCode     VARCHAR(40)  COLLATE utf8mb4_bin NOT NULL,
    Description   VARCHAR(100) NOT NULL,
    DisplayOrder  INT          NOT NULL,
    IsActive      BOOLEAN      NOT NULL DEFAULT TRUE,
    PRIMARY KEY (IndicatorName, ValueCode),
    FOREIGN KEY (IndicatorName) REFERENCES Indicator (IndicatorName)
);

CREATE TABLE IndicatorBinding (
    TableName     VARCHAR(64) NOT NULL,
    ColumnName    VARCHAR(64) NOT NULL,
    IndicatorName VARCHAR(40) NOT NULL,
    PRIMARY KEY (TableName, ColumnName),
    FOREIGN KEY (IndicatorName) REFERENCES Indicator (IndicatorName)
);

CREATE TABLE AuditLog (
    AuditID          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    TableName        VARCHAR(64)  NOT NULL,
    Operation        ENUM('INSERT', 'UPDATE') NOT NULL,
    RecordId         VARCHAR(100) NOT NULL,
    ChangedBy        VARCHAR(288) NOT NULL,
    ChangedByStaffID INT          NULL,
    ChangedAt        DATETIME(6)  NOT NULL,
    OldValues        JSON         NULL,
    NewValues        JSON         NOT NULL,
    FOREIGN KEY (ChangedByStaffID) REFERENCES StaffMember (StaffID),
    INDEX idx_audit_record (TableName, RecordId, ChangedAt),
    INDEX idx_audit_staff  (ChangedByStaffID, ChangedAt)
);