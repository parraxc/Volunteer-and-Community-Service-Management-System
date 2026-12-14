"""Source/build contract checks; does not connect to or modify MySQL."""
import hashlib
import importlib.util
from pathlib import Path
import re
import tempfile
import unittest
ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location('generator',ROOT/'audit/generate_history.py')
g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)

def source_metadata():
    text=(ROOT/'volunteer_DB/01_tables/01_tables.sql').read_text()
    result={}
    for table,body in re.findall(r'CREATE TABLE\s+(\w+)\s*\((.*?)\);',text,re.S|re.I):
        primary=re.search(r'PRIMARY KEY\s*\(([^)]+)\)',body,re.I)
        keys={x.strip() for x in primary[1].split(',')} if primary else set()
        cols=[]
        for line in body.splitlines():
            match=re.match(r'\s*(\w+)\s+(VARCHAR\(\d+\)|CHAR\(\d+\)|DATETIME(?:\(\d+\))?|DECIMAL\(\d+,\d+\)|ENUM\s*\([^)]*\)|BIGINT(?: UNSIGNED)?|INT|BOOLEAN|DATE|JSON)(?![A-Za-z])(.*)',line,re.I)
            if not match:continue
            name,typ,tail=match.groups()
            if typ.upper()=='BOOLEAN':typ='tinyint(1)'
            is_text=typ.lower().startswith(('varchar','char','enum'))
            coll=re.search(r'COLLATE\s+(\w+)',tail,re.I)
            cols.append(dict(name=name,type=typ.lower() if not typ.upper().startswith('ENUM') else typ,
                pk=name in keys or 'PRIMARY KEY' in tail.upper(),
                charset='utf8mb4' if is_text else None,
                collation=(coll[1] if coll else 'utf8mb4_0900_ai_ci') if is_text else None))
        result[table]=cols
    return result

class IntegrationContract(unittest.TestCase):
    def test_every_source_table_and_attribute(self):
        tables=source_metadata();sql,names=g.render('volunteer_db',tables)
        self.assertEqual(len(tables),16)
        self.assertEqual(len(names),16)
        for name in names:
            self.assertIn('CREATE TABLE IF NOT EXISTS '+g.ident(name+'History'),sql)
            for col in tables[name]:
                self.assertIn(g.ident(col['name']),sql)
            for event in ['insert','update','delete']:
                self.assertIn(g.ident('ah_'+name+'_'+event+'_capture'),sql)
    def test_manifest_hashes(self):
        for line in (ROOT/'manifest.txt').read_text().splitlines():
            if not line or line.startswith('#'):continue
            kind,path,digest=line.split()
            self.assertIn(kind,{'sql','gen','check','file','migration'})
            if digest!='GENERATED':self.assertEqual(hashlib.sha256((ROOT/path).read_bytes()).hexdigest(),digest,path)
    def test_manifest_dependencies(self):
        paths=[line.split()[1] for line in (ROOT/'manifest.txt').read_text().splitlines() if line and not line.startswith('#')]
        before=lambda a,b:self.assertLess(paths.index(a),paths.index(b))
        before('audit/00_infrastructure.sql','audit/history.generated.sql')
        before('audit/generate_history.py','audit/generate_history.sh')
        before('audit/generate_history.sh','audit/history.generated.sql')
        before('audit/history.generated.sql','volunteer_DB/02_routines/01_save_assigment_procedure.sql')
        before('audit/history.generated.sql','volunteer_DB/04_seed/01_sample_data.sql')
        before('audit/02_read_access.sql','scripts/generate_roles.sh')
    def test_generator_file_is_verified(self):
        self.assertIn('file     audit/generate_history.py',(ROOT/'manifest.txt').read_text())
        self.assertIn('sql|gen|check|file|migration)',(ROOT/'build.sh').read_text())
    def test_no_caller_identity_in_rejection_helper(self):
        s=(ROOT/'audit/00_infrastructure.sql').read_text()
        signature=s.split('PROCEDURE RecordRejectedAttempt(')[1].split(')\nSQL SECURITY')[0]
        self.assertNotIn('p_actor',signature)
        self.assertNotIn('p_staff',signature)
        self.assertIn('UTC_TIMESTAMP(6),USER()',s)
    def test_attempt_values_captured(self):
        for file in (ROOT/'volunteer_DB/02_routines').glob('0[12]_*.sql'):
            s=file.read_text()
            self.assertEqual(s.count('CALL RecordRejectedAttempt'),6)
            self.assertIn("JSON_OBJECT('VolunteerID',p_VolunteerID",s)
            self.assertNotIn("v_errno, ': ', v_text",s)
    def test_no_secrets_in_attempt_payload(self):
        s=(ROOT/'audit/00_infrastructure.sql').read_text().lower()
        for name in ['password','credential','token']:self.assertNotIn(name,s)

if __name__=='__main__':unittest.main()
