from pathlib import Path
import duckdb
import pytest
from gui.warehouse_service import WarehouseService
from gui.db import AppError
ROOT=Path(__file__).resolve().parents[2]

def fixture_warehouse(path):
    db=duckdb.connect(str(path))
    db.execute((ROOT/'warehouse/01_schema.sql').read_text())
    db.execute((ROOT/'warehouse/02_dim_date.sql').read_text())
    db.execute("ATTACH ':memory:' AS ods")
    db.execute('''CREATE TABLE ods.Volunteer(VolunteerID INT,VolunteerName VARCHAR,BackgroundCheck BOOLEAN);
    INSERT INTO ods.Volunteer VALUES(1,'Example Volunteer',true);
    CREATE TABLE ods.StaffMember(StaffID INT,StaffName VARCHAR);
    INSERT INTO ods.StaffMember VALUES(2,'Example Coordinator');
    CREATE TABLE ods.Event(EventID INT,EventName VARCHAR,EventDate DATE,CoordinatorID INT);
    INSERT INTO ods.Event VALUES(1,'Example Event','2026-12-14',2);
    CREATE TABLE ods.Shift(ShiftID INT,EventID INT,ShiftRole VARCHAR,Capacity INT,StartDateTime TIMESTAMP,EndDateTime TIMESTAMP);
    INSERT INTO ods.Shift VALUES(1,1,'SORTING',10,'2026-12-14 09:00','2026-12-14 12:00');
    CREATE VIEW ods.v_ShiftDecoded AS SELECT *, 'Food sorting' AS ShiftRoleDescription FROM ods.Shift;
    CREATE TABLE ods.AssignmentStatus(StatusName VARCHAR,HoldSeat BOOLEAN);
    INSERT INTO ods.AssignmentStatus VALUES('Scheduled',true),('Completed',true),('Cancelled',false);
    CREATE TABLE ods.VolunteerShift(VolunteerID INT,ShiftID INT,StatusName VARCHAR,CheckInTime TIMESTAMP,CheckOutTime TIMESTAMP,ApprovedAt TIMESTAMP);
    INSERT INTO ods.VolunteerShift VALUES(1,1,'Scheduled',NULL,NULL,NULL);
    CREATE TABLE ods.VolunteerHours(VolunteerID INT,ShiftID INT,HoursWorked DECIMAL(8,2));''')
    db.execute((ROOT/'warehouse/03_initial_load.sql').read_text())
    return db

def incremental(db):
    db.execute('DROP TABLE IF EXISTS batch')
    db.execute((ROOT/'warehouse/04_incremental_load.sql').read_text())

def test_existing_unapproved_changes_and_repeated_load(tmp_path):
    db=fixture_warehouse(tmp_path/'wh.duckdb')
    db.execute("UPDATE ods.VolunteerShift SET StatusName='Completed',CheckInTime='2026-12-14 09:00',CheckOutTime='2026-12-14 12:00'")
    incremental(db)
    assert db.execute('SELECT status,attended_hours,approved_hours FROM fact_assignment').fetchone()==('Completed',3,None)
    incremental(db)
    assert db.execute('SELECT COUNT(*) FROM fact_assignment').fetchone()[0]==1
    assert db.execute('SELECT rows_loaded FROM load_watermark').fetchone()[0]==0
    db.execute("UPDATE ods.VolunteerShift SET StatusName='Cancelled'")
    incremental(db)
    assert db.execute('SELECT holds_seat FROM fact_assignment').fetchone()[0] is False
    db.close()

def test_real_reporting_sql_and_bounded_adapter(tmp_path,monkeypatch):
    wh=tmp_path/'wh.duckdb';report=tmp_path/'report.duckdb'
    db=fixture_warehouse(wh)
    db.execute("UPDATE ods.VolunteerShift SET StatusName='Completed',CheckInTime='2026-12-14 09:00',CheckOutTime='2026-12-14 12:00',ApprovedAt='2026-12-14 12:05'")
    db.execute('INSERT INTO ods.VolunteerHours VALUES(1,1,3)')
    incremental(db);db.close()
    with duckdb.connect(str(report)) as r:
        r.execute("ATTACH '"+str(wh).replace("'","''")+"' AS wh (READ_ONLY)")
        r.execute((ROOT/'warehouse/05_reporting.sql').read_text())
    monkeypatch.setenv('GUI_REPORTING_DB',str(report));monkeypatch.setenv('GUI_WAREHOUSE_DB',str(wh))
    service=WarehouseService()
    result=service.read('events',{'quarter':'2026-Q4','limit':1})
    assert result['total']==1 and result['rows'][0]['approved_hours']==3
    assert service.read('events',{'quarter':'2026-Q3'})['rows']==[]
    assert service.read('volunteers',{})['rows'][0]['approved_hours']==3
    assert service.status()['ready'] and service.status()['watermarks']
    with pytest.raises(AppError):service.read('events; DROP TABLE anything',{})
    with pytest.raises(AppError):service.start_load()
