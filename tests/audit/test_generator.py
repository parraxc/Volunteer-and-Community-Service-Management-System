"""Offline generator checks. These are NOT MySQL integration evidence."""
import importlib.util
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location('audit_generator',ROOT/'audit/generate_history.py')
g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
def col(name,type='int',pk=False,charset=None,collation=None):
    return dict(name=name,type=type,pk=pk,charset=charset,collation=collation)

class GeneratorTests(unittest.TestCase):
    def setUp(self):self.tables={'Volunteer':[col('VolunteerID',pk=True),col('Name','varchar(100)')]}
    def test_full_snapshot(self):
        s,n=g.render('volunteer_db',self.tables)
        self.assertEqual(n,['Volunteer']);self.assertIn('`Name` varchar(100) NULL',s)
    def test_three_events(self):
        s,_=g.render('volunteer_db',self.tables)
        for event in ['INSERT','UPDATE','DELETE']:self.assertIn('AFTER '+event+' ON `Volunteer`',s)
    def test_immutable(self):
        s,_=g.render('volunteer_db',self.tables)
        for event in ['UPDATE','DELETE']:self.assertIn('BEFORE '+event+' ON `VolunteerHistory`',s)
    def test_database_clock_and_actor(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn('UTC_TIMESTAMP(6)',s);self.assertIn('USER()',s)
        self.assertNotIn('CURRENT_USER()',s)
    def test_no_commit_in_capture(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertNotIn('COMMIT',s)
    def test_before_after(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn("'Name', OLD.`Name`",s);self.assertIn("'Name', NEW.`Name`",s)
    def test_view_validity_without_updates(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn('LEAD(AuditValidFrom)',s);self.assertNotIn('UPDATE `VolunteerHistory` SET',s)
    def test_grid_one_row_per_attribute(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn("'Name' AS AttributeName",s);self.assertIn("'VolunteerID' AS AttributeName",s)
    def test_excludes_infrastructure(self):
        for name in ['AuditLog','AuditRejectedAttempt','VolunteerHistory']:
            self.assertFalse(g.selected(name))
    def test_no_primary_key_fails(self):
        with self.assertRaises(ValueError):g.render('volunteer_db',{'Bad':[col('Name')]})
    def test_metadata_collision_fails(self):
        with self.assertRaises(ValueError):g.render('volunteer_db',{'Bad':[col('AuditVersionId',pk=True)]})
    def test_identifier_injection_rejected(self):
        with self.assertRaises(ValueError):g.ident('x`; DROP TABLE StaffMember;')
    def test_new_column_generated_automatically(self):
        old={'VolunteerHistory':[col('VolunteerID',pk=True)]}
        s,_=g.render('volunteer_db',self.tables,old)
        self.assertIn('ALTER TABLE `VolunteerHistory` ADD COLUMN `Name`',s)
    def test_type_widen_generated(self):
        old={'VolunteerHistory':[col('VolunteerID',pk=True),col('Name','varchar(20)')]}
        s,_=g.render('volunteer_db',self.tables,old)
        self.assertIn('MODIFY COLUMN `Name` varchar(100)',s)
    def test_narrowing_refused(self):
        old={'VolunteerHistory':[col('VolunteerID',pk=True),col('Name','varchar(200)')]}
        with self.assertRaises(ValueError):g.render('volunteer_db',self.tables,old)
    def test_deleted_column_history_not_dropped(self):
        old={'VolunteerHistory':[col('VolunteerID'),col('Name','varchar(100)'),col('Retired','int')]}
        s,_=g.render('volunteer_db',self.tables,old)
        self.assertNotIn('DROP COLUMN',s);self.assertIn("'Retired' AS AttributeName",s)
    def test_deterministic(self):self.assertEqual(g.render('volunteer_db',self.tables),g.render('volunteer_db',self.tables))
    def test_json_composite_key(self):
        expr=g.key_expr(['VolunteerID','ShiftID'],'NEW')
        self.assertIn('JSON_OBJECT',expr);self.assertIn('NEW.`ShiftID`',expr)
    def test_case_sensitive_record_key(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn('`AuditRecordKey` VARCHAR(1000) COLLATE utf8mb4_bin',s)
    def test_schema_qualified_grants(self):
        s,_=g.render('volunteer_db',self.tables)
        self.assertIn('ON `volunteer_db`.`Volunteer`',s)
    def test_safe_decimal_and_integer_widen(self):
        self.assertTrue(g.safe_widen(col('x','decimal(5,2)'),col('x','decimal(8,3)')))
        self.assertFalse(g.safe_widen(col('x','decimal(5,2)'),col('x','decimal(5,3)')))
        self.assertTrue(g.safe_widen(col('x','int'),col('x','bigint')))
    def test_all_exit_handlers_rollback_before_logging(self):
        for file in (ROOT/'volunteer_DB/02_routines').glob('0[12]_*.sql'):
            text=file.read_text()
            handlers=text.split('DECLARE EXIT HANDLER')[1:]
            self.assertEqual(len(handlers),6)
            for handler in handlers:
                self.assertLess(handler.index('ROLLBACK;'),handler.index('CALL RecordRejectedAttempt'))
    def test_helper_internal_no_role_execute(self):
        text=(ROOT/'audit/00_infrastructure.sql').read_text()
        self.assertNotIn("TO 'coordinator_role'",text);self.assertNotIn("TO 'manager_role'",text)
        self.assertLess(text.index('INSERT INTO AuditRejectedAttempt'),text.index('    COMMIT;'))

if __name__=='__main__':unittest.main()
