## Project Identification 

| Item | Information |
|---|---|
| Project title | Volunteer and Community Service Management System|
| Prepared by | Christian Parra, Prabhas Penumatsa|
| Course | CS 437: Database Systems Implementation |
| Version| 2.0|

## Business Problem and Project Purpose 
Nonprofit organizations need a centralized system for managing their volunteers and community service opportunities. Many organizations rely on tracking volunteers by simple spreadsheet tracking or on paper. Not only does this lead to inaccurate information, but it also makes reporting a volunteer's hours difficult and tedious. 

The purpose of this project is to create a relational database that allows organizations and their staff to maintain accurate volunteer information, assign volunteers to shifts, track shift check-in and check-out, and record volunteer hours, look up volunteers by their skills, and produce reports for grant or impact reporting.

| In scope | Out of scope |
|---|---|
| Volunteer contact information and background-check status | Mobile application development |
| Event and shift information | Public website development |
| Assignment of volunteers to shifts and attendance recording | Online volunteer registration (volunteers do not use the database) |
| Coordinator approval of volunteer hours | Outcome tracking and long-term impact measurement |
| Role-based access, with permissions kept as data | Expiry or yearly renewal of background checks |
| Audit history of every change, and a journal of rejected requests | Correction of approved hours |
| Assignment statuses, allowed transitions and reference values kept as data | Deleting records (no role can delete) |
| Operational reports and SQL queries | Multi-day events and overnight shifts |
| Data warehouse and reporting database for analysis and grant reporting | |
| A rebuildable, versioned database: build from a manifest, tagged releases, schema versions | |
| A graphical client that uses the database through its procedures and views, with each user's own login | |

## Stakeholder and user roles
| Stakeholder | Responsibilities | Database needs |
|---|---|---|
| Manager | Oversees events and staff | Add and update events and staff members; assign Event Coordinators to events; maintain reference values (such as shift roles); view events, shifts, volunteers, skills, assignments and approved hours; view the audit trail and the journal of rejected requests; may save assignments and approve hours for any event |
| Event Coordinator | Leads events | Add and update volunteers, volunteer skills, skills and shifts; assign volunteers to shifts and record attendance; approve volunteer hours for their own events; view events, assignments and approved hours |
| Staff Member | Works with volunteers | View events, shifts, volunteers, skills and assignments |
| Volunteer | Volunteers at an event | Is represented in the database; does not use the database |
| Database administrator | Builds, upgrades and releases the database | Runs the build, schema migrations and verification; not an operational role |
| Client application (GUI) | Presents the database to the three staff roles | Connects with each person's own database login; the database, not the application, enforces permissions |



## Role permissions
V = view, A = add, U = update, X = execute. No role can delete records. Permissions are rows in `RoleEntitlement`; the build generates the database roles and grants from them. A scope of "own events" means only events whose assigned coordinator is the logged-in person. A person's identity is the connected database login, mapped to `StaffMember.DbUsername`; it is never a parameter.

| Data or object | Manager | Event Coordinator | Staff Member |
|---|---|---|---|
| StaffMember | V, A, U | none | none |
| Event | V, A, U | V | V |
| Shift | V | V, A, U | V |
| Volunteer | V | V, A, U | V |
| Skill, VolunteerSkill | V | V, A, U | V |
| VolunteerShift | V | V (changed only through SaveAssignment) | V |
| VolunteerHours | V | V (created only by ApproveHours) | none |
| Indicator, IndicatorBinding | V | V | V |
| IndicatorValue | V, A, U | V | V |
| Decoded views (v_ShiftDecoded, v_IndicatorValues) | V | V | V |
| SaveAssignment procedure | X (any event) | X (any event) | none |
| ApproveHours procedure | X (any event) | X (own events only) | none |
| v_AuditTrail (audit trail, one row per changed attribute) | V | none | none |
| AuditRejectedAttempt (journal of rejected requests) | V | none | none |
| History tables and timeline views | none (read through v_AuditTrail) | none | none |
| AssignmentStatus (the statuses and which of them hold a seat) | V | V | V 
| Role, RoleEntitlement, AssignmentTransition | none (changed only by the database administrator, through the build or a migration) | none | none |

## Functional requirements
| ID | Functional requirement | Priority | Related data/entities |
|---|---|---|---|
| FR-01 | The system shall store one record for each event, with its name, its date, and its assigned Event Coordinator. | High | Event, StaffMember |
| FR-02 | The system shall store one record for each staff member, with name, role (Manager, Event Coordinator or Staff Member) and the unique database login name that identifies the person. | High | StaffMember, Role |
| FR-03 | The system shall store one record for each volunteer, with name, contact information (phone number and email), and whether the volunteer's background check is verified (yes/no). | High | Volunteer |
| FR-04 | The system shall store one record for each shift, with its event, role, capacity, and start and end date/time. The role is a coded reference value. | High | Event, Shift, IndicatorValue |
| FR-05 | The system shall store one record for one volunteer's assignment to one shift (VolunteerShift), with a status, check-in time, check-out time and, once the hours are approved, who approved them and when. | High | Shift, Volunteer, VolunteerShift, AssignmentStatus |
| FR-06 | The system shall store one record of the hours worked for each approved assignment. | High | VolunteerHours, VolunteerShift |
| FR-07 | The system shall store a record for each of a volunteer's skills. | Low | Skill, VolunteerSkill |
| FR-08 | The system shall prevent a volunteer from being assigned to the same shift more than once. | High | Volunteer, VolunteerShift |
| FR-09 | The system shall prevent a volunteer who does not have a verified background check from being assigned a shift. | High | Volunteer, VolunteerShift |
| FR-10 | The system shall prevent a volunteer from being assigned to overlapping shifts. Back-to-back shifts are allowed. | High | Shift, VolunteerShift |
| FR-11 | The system shall prevent a volunteer from being assigned to a shift that is at full capacity. | High | Shift, VolunteerShift |
| FR-12 | The system shall allow the Event Coordinator assigned to an event, or a Manager, to approve a volunteer's hours for a Completed shift of that event. | High | Event, StaffMember, VolunteerShift |
| FR-13 | The system shall add the volunteer's hours to VolunteerHours when hours for a Completed shift are approved. | High | VolunteerHours, VolunteerShift |
| FR-14 | The system shall reject the approval of hours by any login other than the Event Coordinator assigned to the event or a Manager. | High | Event, StaffMember, VolunteerShift |
| FR-15 | The system shall limit each staff role to the data and actions permitted for that role. The permissions are stored as data, and the database roles and grants are generated from them. | High | Role, RoleEntitlement, StaffMember |
| FR-16 | The system shall record a history version whenever a record in any business or configuration table is added, changed or deleted, including the full row, what changed, who changed it (database login and mapped staff member) and when (UTC). History cannot be changed or deleted by any role, including the administrator account. | High | History tables, v_AuditTrail, StaffMember |
| FR-17 | The system shall set an assignment's status from its attendance times: recording a check-in sets In-Progress, and recording a check-out sets Completed. | High | VolunteerShift, AssignmentStatus |
| FR-18 | The system shall process simultaneous assignment requests so that the capacity and overlap rules cannot be violated by concurrent changes. | High | Shift, Volunteer, VolunteerShift |
| FR-19 | The system shall prevent changes to events, shifts and staff roles that would invalidate existing assignments, attendance or approvals. | Medium | Event, Shift, StaffMember, VolunteerShift |
| FR-20 | The system shall keep the assignment workflow as data: the valid statuses, which status is initial, which statuses hold a seat or expect check-in and check-out, and which role may make each status change are rows in AssignmentStatus and AssignmentTransition, and are enforced from those rows. | High | AssignmentStatus, AssignmentTransition |
| FR-21 | The system shall keep coded reference values (such as shift roles) as data. A shift's role must be an active value of its reference list. A value is retired by marking it inactive, never deleted, and its code cannot change; to replace a value, a new one is added and the old one retired. The decoded descriptions and the list of active values are available through views. | Medium | Indicator, IndicatorValue, IndicatorBinding |
| FR-22 | The system shall record every request that SaveAssignment or ApproveHours rejects (login, procedure, submitted values, error class, message, time) in a journal that survives the rollback of the rejected work. Managers can read the journal. | Medium | AuditRejectedAttempt |
| FR-23 | The system shall report every business-rule failure with an error class, a code and a message of the form `class: text`: invalid (45100), conflict (45200), not_found (45300), forbidden (45400), critical (45900), and retry (40001) for deadlocks and lock timeouts. | Medium | Procedures and triggers |
| FR-24 | The system shall identify who performs an action from the connected database login, mapped to StaffMember.DbUsername, and never from a value the caller supplies. | High | StaffMember |
| FR-25 | The system shall provide a data warehouse and a reporting database, loaded read-only from the operational database, that support the analytical reports (RQ-12 to RQ-16), can be loaded incrementally, and can be rebuilt from the operational database. | Medium | fact_assignment, dim tables, rpt tables |

## Non-functional requirements
| ID | Non-functional requirement | Priority |
|---|---|---|
| NFR-01 | The database shall be rebuildable from a clean checkout with one command. Every build input is hash-verified against a manifest, the build stops at the first error, and it refuses to overwrite an existing database unless told to. | High |
| NFR-02 | A release shall be a git tag that the build takes as input: the build checks out exactly that commit in a clean worktree, builds it, and runs the verification suite there. The evidence logs record the commit. | High |
| NFR-03 | The database shall version itself: a schema-version register, a version stamp on every stored routine, and numbered migrations from one version to the next. An upgrade from version N to N+1 shall keep all existing data, and a migrated database shall have the same structure as a fresh build of the latest version. | High |
| NFR-04 | The entity-relationship diagram shall be generated from the live schema and kept in the repository. If the diagram and the schema disagree, the verification suite fails. | High |
| NFR-05 | The system shall stay correct and responsive at 50,000 assignments (about 250,000 rows including history). A one-week attendance range query shall complete in under 10 ms, history shall be paged by keyset rather than by skipping rows, and under 8 concurrent sessions a shift's capacity shall never be exceeded. | High |
| NFR-06 | Every requirement shall be traceable to a design decision, a database object, an automated test and its executed result for the tagged release. | High |
| NFR-07 | No credential shall be stored in the repository. Login files are kept outside it and database accounts for testing are provisioned from an example file. | High |


## Data Requirements
| Data subject | Information to store | Identifier |
|---|---|---|
| StaffMember | Staff member name, role, unique database login name | StaffID |
| Role | Role name and the database role it maps to | RoleName |
| Event | Event name, event date, assigned event coordinator | EventID |
| Shift | Event, shift role (reference value code), capacity, start and end date/time | ShiftID |
| Volunteer | Name, phone number, email, background check verified (yes/no) | VolunteerID |
| VolunteerShift | Volunteer, shift, status, check-in and check-out time, approved by (staff member) and approved at (UTC) | Composite VolunteerID/ShiftID |
| VolunteerHours | Volunteer, shift, hours worked | Composite VolunteerID/ShiftID |
| Skill | Skill and its description | SkillCode |
| VolunteerSkill | Volunteer, skill | Composite VolunteerID/SkillCode |
| AssignmentStatus | Status name; whether it is the initial status, holds a seat, expects check-in, expects check-out, requires the full shift; which event sets it (check-in or check-out). Currently Scheduled, In-Progress, Completed, No-Show, Cancelled | StatusName |
| AssignmentTransition | The status an assignment may move from, the status it may move to, and the role that may make the change | Composite FromStatus/ToStatus/StaffRole |
| Asset | Name of a table, view or procedure that permissions refer to, and its type | AssetName |
| RoleEntitlement | Role, asset, permission (view, insert, update, execute) and scope (all, or own events) | Composite StaffRole/AssetName/Permission |
| Indicator | A named list of reference values | IndicatorName |
| IndicatorBinding | The table column that uses an indicator list | Composite TableName/ColumnName |
| IndicatorValue | List, value code, description, display order, active flag | Composite IndicatorName/ValueCode |
| History tables (one per table above) | A full snapshot of the row at every version, its before and after values, the operation, the UTC time, the database login, the mapped staff member and the request it belongs to | AuditVersionId |
| AuditRejectedAttempt | A request that SaveAssignment or ApproveHours rejected: who, which procedure, the submitted values, the error returned (state, number, message) and when | AttemptID |
| SchemaVersion | Schema version, description, time applied, git commit and checksum | Version |
| Warehouse (DuckDB) | Date, volunteer, event and shift dimensions and an assignment fact table, load bookkeeping, and the pre-aggregated reporting tables | Surrogate keys per table |

## Business rules and validation rules
| ID | Business rule | Database enforcement |
|---|---|---|
| BR-01 | Every event must have a unique Event ID. | Primary key on Event |
| BR-02 | Each volunteer must have a unique Volunteer ID. | Primary key on Volunteer |
| BR-03 | Each shift must belong to exactly one event. | NOT NULL foreign key from Shift(EventID) to Event(EventID) |
| BR-04 | Each event must have one assigned Event Coordinator. | NOT NULL foreign key from Event to StaffMember |
| BR-05 | An event's assigned coordinator must be a staff member whose role is Event Coordinator. | BEFORE INSERT and BEFORE UPDATE triggers on Event |
| BR-06 | A staff member's role must be one of the roles defined in Role (Manager, Event Coordinator, Staff Member). | Foreign key from StaffMember to Role |
| BR-07 | A shift's capacity must be greater than zero, and its end must be later than its start. | Same-row CHECK constraints on Shift |
| BR-08 | A shift must start and end on its event's date. | BEFORE INSERT and BEFORE UPDATE triggers on Shift |
| BR-09 | A volunteer can be assigned to many shifts, and a shift can have many volunteers. | VolunteerShift junction table with foreign keys to Volunteer and Shift |
| BR-10 | A volunteer may be assigned to the same shift no more than once. | Composite primary key on VolunteerShift (VolunteerID, ShiftID); a duplicate is reported as a conflict |
| BR-11 | A volunteer may be assigned to a shift only if the volunteer's background check is verified. | BEFORE INSERT and BEFORE UPDATE triggers on VolunteerShift |
| BR-12 | The number of assignments whose status holds a seat (all except Cancelled) must not exceed the shift's capacity. | BEFORE INSERT trigger on VolunteerShift, and BEFORE UPDATE when an assignment returns to a seat-holding status; SaveAssignment locks the Shift row before the count |
| BR-13 | A volunteer may not have two seat-holding assignments that overlap in time; back-to-back shifts are allowed. | BEFORE INSERT and BEFORE UPDATE triggers on VolunteerShift: reject if the new start is before an existing end and the new end is after an existing start |
| BR-14 | Check-in and check-out times are recorded only for an existing assignment. | Columns of VolunteerShift; no separate attendance table |
| BR-15 | An assignment's status must be one of the statuses defined in AssignmentStatus. | Foreign key from VolunteerShift to AssignmentStatus, and a trigger check that rejects an unknown status |
| BR-16 | An assignment's times must agree with its status: a status that expects a check-in or a check-out requires it, and any other status has none (Scheduled, No-Show and Cancelled have none; In-Progress has a check-in only; Completed has both). | BEFORE INSERT and BEFORE UPDATE triggers on VolunteerShift, comparing the times with the status's ExpectsCheckIn and ExpectsCheckOut flags |
| BR-17 | A check-in time must fall within the shift, and a check-out time must fall on the event's date. | BEFORE UPDATE trigger on VolunteerShift |
| BR-18 | A check-out time must be later than the check-in time, and a check-out needs a check-in. | Same-row CHECK constraint and a BEFORE UPDATE trigger on VolunteerShift |
| BR-19 | An assignment cannot be deleted; a withdrawing volunteer is marked Cancelled. | BEFORE DELETE trigger on VolunteerShift |
| BR-20 | An assignment's status may change only along a row of AssignmentTransition that names the role of the person making the change. Currently: Scheduled to In-Progress, Completed, No-Show or Cancelled; In-Progress to Completed; Cancelled to Scheduled; Completed and No-Show are final. A role with no matching row is rejected as forbidden, and a change no role may make is rejected as a conflict. Returning to Scheduled re-runs BR-11, BR-12 and BR-13. | BEFORE UPDATE trigger on VolunteerShift, reading AssignmentTransition |
| BR-21 | Hours may be approved only for a Completed assignment, and only by the Event Coordinator assigned to that shift's event or by a Manager (the scope of the ApproveHours entitlement). | Stored procedure ApproveHours, which reads the caller's scope from RoleEntitlement, validates both conditions, then records approved-by and approved-at |
| BR-22 | When hours are approved, one VolunteerHours record is created for the assignment, with hours worked equal to check-out minus check-in, rounded to two decimals. Approval is rejected if the rounded result is not greater than zero. | Same stored procedure, in a single transaction with the approval; VolunteerHours is written no other way |
| BR-23 | Hours worked in a VolunteerHours record must be greater than zero. | Same-row CHECK (HoursWorked > 0) on VolunteerHours |
| BR-24 | Once an assignment's hours are approved, the assignment record cannot be changed. | BEFORE UPDATE trigger on VolunteerShift, rejects any change when approved-at is set |
| BR-25 | A volunteer may have more than one skill, and a skill may belong to multiple volunteers. | VolunteerSkill junction table with composite primary key (VolunteerID, SkillCode) and foreign keys |
| BR-26 | Each staff member must have a unique database login name. | UNIQUE NOT NULL column on StaffMember |
| BR-27 | Each role may perform only the actions its entitlements allow. | RoleEntitlement and Asset rows; the build generates the MySQL roles and grants from them and fails if the grants and the data disagree; EXECUTE on SaveAssignment and ApproveHours; no INSERT, UPDATE or DELETE on VolunteerShift or VolunteerHours for operational roles |
| BR-28 | The staff member who acts is identified by the logged-in database user, not by a value the caller supplies. A login that is not a registered staff member is rejected. | SaveAssignment and ApproveHours take no staff parameter; they match USER() to StaffMember.DbUsername |
| BR-29 | Every insert, update and delete on a business or configuration table creates a history version in the same transaction as the change. | Generated AFTER INSERT, AFTER UPDATE and AFTER DELETE triggers on each table, writing to its History table |
| BR-30 | History versions cannot be changed or deleted. | No UPDATE or DELETE privilege for any role, plus BEFORE UPDATE and BEFORE DELETE triggers on each History table that reject the change |
| BR-31 | An event's date cannot change once the event has shifts. | BEFORE UPDATE trigger on Event |
| BR-32 | A shift's event, start time, end time and capacity cannot change once any assignment exists for the shift. | BEFORE UPDATE trigger on Shift |
| BR-33 | A staff member's role cannot change from Event Coordinator while that person is the assigned coordinator of any event. | BEFORE UPDATE trigger on StaffMember |
| BR-34 | A new assignment must have the initial status (Scheduled) and no attendance times. | SaveAssignment, and the BEFORE INSERT trigger on VolunteerShift |
| BR-35 | An assignment's status is set from newly recorded attendance times: a first check-in sets In-Progress, and a check-out sets Completed (including when both are recorded together on a Scheduled assignment). A requested status that contradicts the times is rejected. | BEFORE UPDATE trigger on VolunteerShift, using the SetByEvent column of AssignmentStatus |
| BR-36 | VolunteerHours records cannot be changed or deleted. | BEFORE UPDATE and BEFORE DELETE triggers on VolunteerHours; no UPDATE or DELETE grants |
| BR-37 | Assignments are created and changed through SaveAssignment, which handles one request at a time for a given volunteer and shift. | SaveAssignment locks the Volunteer row, then the Shift row, then the assignment, under READ COMMITTED; no direct INSERT or UPDATE grants on VolunteerShift |
| BR-38 | The volunteer and the shift of an existing assignment cannot be changed. | BEFORE UPDATE trigger on VolunteerShift |
| BR-39 | A shift's role must be an active value of the reference list bound to Shift.ShiftRole. A shift column with no binding is a critical configuration error. | BEFORE INSERT and BEFORE UPDATE triggers on Shift, calling fn_indicator_check, which reads IndicatorBinding and IndicatorValue |
| BR-40 | A reference value cannot be deleted, and its code cannot change. | BEFORE DELETE and BEFORE UPDATE triggers on IndicatorValue |
| BR-41 | When SaveAssignment or ApproveHours rejects a request, the work is rolled back and the rejection is then recorded in a separate transaction, so the record survives the rollback. | Handlers in both procedures that write to AuditRejectedAttempt through RecordRejectedAttempt |
| BR-42 | A deadlock or lock timeout inside SaveAssignment or ApproveHours saves nothing and is reported as retry (40001); the caller may run the request again. | Exit handler in both procedures |
| BR-43 | Database errors inside the two procedures are reported in the error classes: a duplicate record is a conflict, a missing referenced record is invalid, a CHECK violation is invalid, and anything else is critical with the original error number. | Exit handlers in both procedures |
| BR-44 | SaveAssignment returns a warning, not an error, when a check-out is recorded before the shift ends and when the assignment fills the shift. A call delivers at most one warning message, which names the condition that applies | One SQLSTATE 01000 signal, the last statement of SaveAssignment |
| BR-45 | Schema changes after version 1 are made only through numbered migrations. An applied migration cannot be edited, and a migration must record its own version. | manifest kind `migration`, scripts/migrate.sh, stored checksums in SchemaVersion |

## Reports and Queries
Reports RQ-01 to RQ-11 read the operational database. RQ-12 to RQ-16 read the warehouse, which is a snapshot as current as its last load. A quarter is a calendar quarter of the event's date.

| ID | Report/query name | Purpose | Required result |
|---|---|---|---|
| RQ-01 | Volunteer Directory | Give staff an easy way to view and contact volunteers | Volunteer ID, name, phone number, email, and background check verified (yes/no); sorted by volunteer name |
| RQ-02 | Shift Roster | Show which volunteers are assigned to a particular shift | Filtered by Shift ID or Event ID. Event name, Shift ID, shift role, Volunteer ID, volunteer name, and assignment status. Includes every assignment whose status holds a seat (all except Cancelled) |
| RQ-03 | Shift Capacity Report | Show which shifts have space and which are full | Shift ID, event name, role, capacity, number of seat-holding assignments, and remaining spots; includes shifts with no volunteers |
| RQ-04 | Pending Hours Approval Report | Show an Event Coordinator which completed shifts still need hours approved | Filtered by coordinator. Event name, shift role, Volunteer ID, volunteer name, check-in time, check-out time, and calculated hours, for Completed assignments with no approval |
| RQ-05 | Volunteer Hours Summary | Show the total approved hours worked by each individual volunteer | Volunteer ID, volunteer name, and total approved hours (sum of VolunteerHours); can be filtered by a date range on the event date; volunteers with no approved hours show 0 |
| RQ-06 | Event Volunteer Hours Report | Help the staff summarize volunteer participation for a particular event | Event ID, event name, number of volunteers with approved hours (COUNT DISTINCT VolunteerID), and total approved volunteer hours |
| RQ-07 | Volunteer Skills Search | Help the staff find volunteers who have a skill that they may need | Filtered by skill. Volunteer ID, volunteer name, SkillCode, and skill description |
| RQ-08 | Background Check Report | Show the volunteers who are not currently cleared to work a shift | Volunteer ID, volunteer name, and background check verified (volunteers where the value is No) |
| RQ-09 | Attendance Report | Show attendance information for a selected event and/or shift | Filtered by Event ID and/or Shift ID. Volunteer name, event name, shift role, check-in time, check-out time, and status (all statuses included) |
| RQ-10 | Audit Log Report | Let a Manager review who changed what | From v_AuditTrail. Filtered by table (EntityName), record (RecordKey), staff member (HumanActor or StaffId), and/or date range on ChangedAt. Returns EntityName, RecordKey, VersionId, ChangedAt (UTC), RequestId, SystemActor, StaffId, HumanActor, Operation, AttributeName, OldValue and NewValue; one row per changed attribute; sorted newest first. Available to Managers only |
| RQ-11 | Rejected requests | Let a Manager see which requests the procedures refused and why | From AuditRejectedAttempt: who asked, when, the procedure, the error class and the message. Available to Managers only |
| RQ-12 | Hours by quarter and event | Compare participation and hours across events and quarters | From rpt_hours_by_quarter_event (warehouse). For each calendar quarter and event: seats filled, assignments with attended hours, attended hours, assignments with approved hours, and approved hours. |
| RQ-13 | Hours by quarter and shift role | Show which kinds of work take the volunteer time | From rpt_hours_by_quarter_role (warehouse). For each quarter and shift role: seats filled, attended hours and approved hours. |
| RQ-14 | Coordinator workload by quarter | Show how much each coordinator organizes | From rpt_coordinator_workload (warehouse). For each quarter and event coordinator: number of events, seats filled and approved hours. |
| RQ-15 | Volunteer summary | Give grant reports one row per volunteer | From rpt_volunteer_summary (warehouse). For each volunteer, including those with no assignments: background-check status, seats held, assignments with approved hours, total approved hours and the date of the latest approval. |
| RQ-16 | Power BI report queries | Simulate the queries a reporting tool would pull | From warehouse/queries/powerbi_pull.sql. Five queries over the reporting tables: approved hours by quarter and event; approved hours by quarter and shift role with each role's share of its quarter; quarter-over-quarter change in approved hours; coordinator workload by quarter; top ten volunteers by approved hours. |

## Assumptions and Constraints
 
| ID | Assumption |
|---|---|
| AS-01 | Each shift belongs to one event, and an event can have multiple shifts. |
| AS-02 | An event occurs on a single calendar date. Multi-day activities are entered as separate events. |
| AS-03 | Each event has one assigned Event Coordinator. |
| AS-04 | Event Coordinators (or a Manager) are responsible for entering check-in and check-out times. |
| AS-05 | A shift starts and ends on its event's date. Overnight shifts are not supported. |
| AS-06 | A volunteer can participate in multiple different shifts as long as the shifts do not overlap in time. |
| AS-07 | Each volunteer has one current background check status recorded as verified or not verified. Background checks do not expire in this system, and staff update the value manually. |
| AS-08 | A volunteer who withdraws from a shift before it starts is marked Cancelled by staff. A Cancelled assignment does not count toward shift capacity or overlap checks, and it can be reactivated. |
| AS-09 | Volunteer hours are recorded in VolunteerHours only after the assignment is Completed and the hours have been approved by the Event Coordinator assigned to the event or by a Manager. VolunteerHours is created from the attendance record by a stored procedure; the check-in and check-out times on VolunteerShift remain the source of the calculation. |
| AS-10 | A volunteer may leave before a shift ends. Hours worked are calculated from the actual check-in and check-out times and rounded to two decimals. |
| AS-11 | Once hours are approved, the assignment's status and times cannot be changed. Correcting approved hours is outside the scope of this project. |
| AS-12 | A volunteer can have multiple skills, and the same skill can belong to multiple volunteers. |
| AS-13 | Actual check-in times fall within the shift, and check-out times fall on the event's date. |
| AS-14 | An assignment's status is derived from its attendance times. A Scheduled assignment can move directly to Completed when both times are recorded together. |
| AS-15 | Shift and attendance times are event-local; approval, history and journal timestamps are UTC. |
| AS-16 | Changing a volunteer's background check to not verified does not remove existing assignments; it only blocks new or reactivated ones. |
| AS-17 | Each staff member has an individual database login mapped to their staff record. No role can delete records. |
| AS-18 | A Manager may save assignments and approve hours for any event, and an Event Coordinator may save assignments for any event but approve hours only for their own. The history shows which login acted. |
| AS-19 | History records every successful change in the same transaction as the change. Requests rejected by SaveAssignment or ApproveHours are recorded separately in a journal. Other rejected statements (a denied direct write, a denied EXECUTE, a failure before the procedure starts) are not recorded. |
| AS-20 | The first history snapshot of reference data loaded by the build is a baseline, not the original creation event. |
| AS-21 | The warehouse and reporting databases are snapshots refreshed by explicit commands; they are not real time. |
| AS-22 | Whether an assignment holds a seat is read from `AssignmentStatus.HoldSeat`, not from a status name. Today only Cancelled does not hold a seat, and the capacity rule and the reports read the flag. |
| AS-23 | A reference value is retired by marking it inactive and is never deleted; its code cannot change (BR-40). |
| AS-24 | The warehouse is rebuilt after any rebuild of the operational database, and a quarter in its reports is a calendar quarter of the event's date. |
| AS-25 | The reporting database stands in for a reporting tool: Power BI is simulated by running the queries in `warehouse/queries/powerbi_pull.sql` against it (RQ-16). |
 
| ID | Constraint |
|---|---|
| CO-01 | The project uses a relational database: MySQL 8.0.16 or later (which enforces CHECK constraints). It is built and tested on MySQL 26.7.0 on macOS. |
| CO-02 | Rules that compare data across tables are enforced with triggers and stored procedures, because MySQL CHECK constraints cannot reference other tables. |
| CO-03 | Volunteers do not access the database. Staff use it through individual logins, directly or through the graphical client, which connects with each user's own login so the database decides what each person may do. |
| CO-04 | The project uses fictional or sample volunteer data for testing. |
| CO-05 | The system is not made to track the long-term results or impact of community service events. |
| CO-06 | A database administrator can still change grants, drop tables or remove the triggers that protect the history. DDL and TRUNCATE do not fire row triggers. This is outside the protection the system offers. |
| CO-07 | Building needs Python 3.9 or newer (the history generator); the warehouse needs DuckDB. |
| CO-08 | No credential is stored in the repository. Login files live outside it with owner-only permissions, and test accounts are created from an example file (NFR-07). |
| CO-09 | The build is driven by `manifest.txt` and `build.sh`. Rebuilding drops the `volunteer_db` database and its data, and refuses to do so without `--rebuild` (NFR-01). |
| CO-10 | After version 1, schema changes are made only through numbered migrations, and an applied migration is never edited (BR-45, NFR-03). |
| CO-11 | A release is a git tag. The final evidence (logs, scale results, traceability result) is kept in `docs/evidence/` and is valid for that tag only (NFR-02, NFR-06). |
| CO-12 | Scale is demonstrated at 50,000 assignments, generated from a fixed seed (437). The generated data is rebuilt on demand and is not committed (NFR-05). |
| CO-13 | One call to `SaveAssignment` delivers at most one warning message (BR-44), because MySQL keeps only the last signal of a call. |
| CO-14 | The caller may repeat a request that failed with class retry (40001), because that error saves nothing (BR-42). |
| CO-15 | Reading `v_AuditTrail` takes about 0.9 seconds per page at roughly 700,000 history rows. This is a documented limit of the view, measured in the scale study (NFR-05). |
| CO-16 | Roles and grants are generated from `RoleEntitlement`. Changing who may do what is a data change followed by a rebuild or migration, not an application release (FR-15). |
 

## Acceptance criteria and traceability


Each criterion is a statement the automated checks verify. A test's name is its ID, and it appears as a PASS line in the evidence log of the tagged release (`scripts/verify_live.sh`, which also runs `volunteer_DB/06_tests/run_tests.py`). This section is generated from `docs/traceability.csv`, which also names the design decision and the objects for each requirement; `scripts/trace_check.py` checks the matrix against the live schema and the log. A name containing `*` stands for several tests, one per table. Where a requirement lists evidence files instead of or besides tests, the files are produced at release and kept in `docs/evidence/`.
 
| Requirement | Acceptance criterion | Test IDs and evidence |
|---|---|---|
| FR-01 | An event is stored with its name, date and coordinator. An event whose coordinator is not an Event Coordinator is refused. | FR-01..07 fixture entities and M:N skill memberships; BR-05 invalid event coordinator rejected |
| FR-02 | A staff member is stored with a role from the Role list and a unique login name. An unknown role or a repeated login is refused. | BR-06 invalid staff role rejected; BR-26 duplicate login rejected |
| FR-03 | A volunteer is stored with contact information and a background-check flag, and the directory lists every volunteer. | RQ-01 directory includes all fixture volunteers |
| FR-04 | A shift is stored with its event, a coded role, capacity and times. Zero capacity, times outside the event's date, a role code that is not an active reference value, and a missing event are refused. | BR-07 capacity and chronological constraints; BR-08 shift outside event date rejected; BR-39 shift role must be an active reference value; BR-03 missing parent event rejected |
| FR-05 | An assignment is created through SaveAssignment, and approval records who approved it and when. | FR-05 assignment succeeds through procedure; approval metadata is set after approval |
| FR-06 | One hours record exists for each approved assignment and for no other. | FR-13 approve 3.00 hours; hours require exact assignment; final global integrity invariants |
| FR-07 | A volunteer can have several skills and a skill several volunteers, and the skill search finds them. | FR-01..07 fixture entities and M:N skill memberships; RQ-07 skill search handles M:N |
| FR-08 | The same volunteer cannot be assigned to the same shift twice. | FR-08 duplicate assignment rejected |
| FR-09 | A volunteer without a verified background check cannot be assigned; once verified, the assignment is accepted. | FR-09 unverified volunteer rejected; FR-09 verify volunteer then assign |
| FR-10 | Overlapping shifts for one volunteer are refused; back-to-back shifts are accepted. | FR-10 overlap rejected; FR-10 back-to-back accepted |
| FR-11 | A full shift refuses another assignment; cancelling frees a seat; a cancelled assignment cannot return to a full shift. | FR-11 full shift rejected; FR-11 cancellation frees capacity; BR-20 reactivation on full shift rejected |
| FR-12 | Hours can be approved only for a Completed assignment, by the event's coordinator or a Manager. | FR-12 incomplete assignment cannot approve; FR-12 manager may approve hours on any event; E5 approving a Scheduled assignment -> conflict 45200 |
| FR-13 | Approval creates the hours record, equal to check-out minus check-in; a duplicate approval and an approval that rounds to zero are refused and leave nothing behind. | FR-13 approve 3.00 hours; BR-22 duplicate approval rejected; BR-22 rounded-zero approval rolled back; failed approval leaves no hours or metadata |
| FR-14 | Another event's coordinator cannot approve hours. | FR-14 wrong coordinator cannot approve; E6 coordinator of another event -> forbidden 45400 |
| FR-15 | Each role can do only what its entitlements allow, the grants are generated from the data, and the build fails if they disagree. | clean rebuild; FR-15 staff can read volunteer data; FR-15 denied staff write; FR-15 denied coordinator event write; FR-15 denied direct assignment write; FR-15 denied direct hours insert; FR-15 denied staff approved-hours read; FR-15 denied coordinator audit read; FR-15 denied staff audit read; FR-15 denied coordinator journal read; FR-15 denied staff delete |
| FR-16 | Every audited table has a history table and five triggers; every record has history; a change adds exactly one version with the old and new values and the acting staff member; a rollback removes the change and its history together; history cannot be changed or deleted, even by the administrator account. | a history table for every audited base table; 5 audit triggers per table; coverage *: audited records = rows; T1 one update adds exactly one history row; T1 audit trail shows the new value; T4a UPDATE on a history row refused; T4a DELETE on a history row refused; FR-16 mapped actor and audit before/after images; BR-30 history UPDATE blocked by trigger; BR-30 history DELETE blocked by trigger; transaction rollback removes data and history together; killed transaction rolls back data and history |
| FR-17 | A check-in sets In-Progress and a check-out sets Completed. A status that contradicts the times, a check-in outside the shift, a reversed check-out and a next-day check-out are refused. | FR-17 check-in derives In-Progress; FR-17 checkout derives Completed; FR-17 both times derive Completed; FR-17 contradictory status rejected; BR-17 early check-in rejected; BR-17 check-in at end rejected; BR-18 reversed checkout rejected; BR-17 next-day checkout rejected |
| FR-18 | Under simultaneous requests the last seat goes to one volunteer, a volunteer is never given overlapping shifts, and a duplicate approval creates one hours record. | FR-18 two sessions contend for final capacity slot; FR-18 two sessions contend for overlapping assignments; FR-18 simultaneous approval creates one hours record |
| FR-19 | An event's date, a shift's capacity, and a coordinator's role cannot change once assignments depend on them; an unassigned shift can still be edited. | FR-19 event date immutable with shifts; FR-19 shift capacity immutable with assignments; FR-19 coordinator role protected; FR-19 empty shift edits allowed |
| FR-20 | Removing one permitted transition from AssignmentTransition makes that change forbidden. The current transitions are enforced, and final statuses stay final. | FR-20 transition table drives permitted status changes; BR-20 cancel scheduled assignment; BR-20 completed assignment cannot cancel; BR-20 reactivation with free capacity succeeds; BR-20 No-Show is final; BR-16 completed requires times |
| FR-21 | A shift role that is not an active reference value is refused, reference values cannot be deleted, and the decoded views can be read. | BR-39 shift role must be an active reference value; BR-40 reference value cannot be deleted; FR-21 decoded views are readable by every role |
| FR-22 | Every rejected procedure call is journaled with the acting login, and the journal survives the rollback; the journal cannot be changed or deleted; only Managers can read it. | FR-22 rejected request is journaled and class is not_found 45300; every refused procedure call was journaled (E1-E6); journal names the acting person for a forbidden call; T-late the rejection survived the rollback; T4b journal UPDATE refused; T4b journal DELETE refused; P2 manager reads the rejection journal; P6 coordinator cannot read the journal; P8 staff cannot read the journal |
| FR-23 | Each rule failure arrives in its error class: invalid 45100, conflict 45200, not_found 45300, forbidden 45400, critical 45900 (including an unexpected error with its original number), retry 40001 for a lock timeout; an early check-out is a warning, not an error. | E1 unknown volunteer -> not_found 45300; E2 unknown shift -> not_found 45300; E3 unknown status -> invalid 45100; E4 backward transition -> conflict 45200; E6 coordinator of another event -> forbidden 45400; T-late failure after rows changed -> critical 45900; E7 unexpected error -> caller gets critical 45900; BR-42 lock timeout is reported as retry 40001; BR-44 early check-out returns a warning not an error; BR-44 a shift that becomes full returns a warning. Some rules raise a warning (01000) instead of an error. |
| FR-24 | The approver recorded is the connected login's staff member, and history and journal name the same person. | BR-28 approver comes from actual account; FR-16 mapped actor and audit before/after images; journal names the acting person for a forbidden call |
| FR-25 | The warehouse and reporting database are built from the operational database and match it. | warehouse builds from the operational database; warehouse dim_volunteer matches the operational database; warehouse dim_event matches the operational database; warehouse dim_shift matches the operational database; warehouse fact_assignment matches the operational database; warehouse fact_assignment_approved matches the operational database; reporting database builds from the warehouse |
| NFR-01 | A clean checkout builds in one command, and every input is hash-verified. | clean rebuild; evidence: `docs/evidence/*migration*` |
| NFR-02 | A tag builds in a clean worktree and its verification log records the commit. | evidence: `docs/evidence/*release*` |
| NFR-03 | The register is at the latest version, every routine is stamped, and a migration from version 1 to 2 keeps all data and ends with the same structure as a fresh build. | SchemaVersion is at the latest version in the manifest; every SchemaVersion row has a checksum; every routine carries a schema_version stamp (unstamped listed); migration 2 index ix_vs_checkin_out exists; evidence: `docs/evidence/*migration*` |
| NFR-04 | | NFR-04 | ER diagram matches the live schema; warehouse ER diagram matches the schema file| The ER diagrams match the live schema and the warehouse schema file.|
| NFR-05 | At 50,000 assignments the one-week range query is under 10 ms, the keyset page is faster than deep OFFSET, and 400 attempts on 100 seats leave exactly 100 held. | evidence: `docs/evidence/*scale_study*`; evidence: `docs/evidence/*generate_large*` |
| NFR-06 | Every requirement maps to a design decision, an object, a test and its executed result for the tagged release. | traceability matrix is complete and consistent |
| NFR-07 | No login file or password is tracked in the repository. | no credential files tracked; no literal passwords tracked |

## GUI extension supplement

GUI functional requirements: [requirements and traceability](gui/Testing_and_Traceability.md), [technical design](gui/Technical_Design.md), and [setup and demo guide](../gui/README.md). This extension targets current main/v2.0 and has separate offline evidence; live MySQL acceptance and the documented system-identity/EXECUTE-only architecture gaps remain open.
