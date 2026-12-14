"""Explicit synthetic preview for UI rehearsal. Not MySQL/warehouse evidence."""
import ast
from datetime import date,datetime
import json
from pathlib import Path
import re
import sqlite3
import threading
from .db import AppError,MySQLRepository,pagination,validate_values,validate_key
ROOT=Path(__file__).resolve().parents[1]

def reference_rows(table):
    text=(ROOT/'volunteer_DB/01_tables/02_reference_data.sql').read_text();out=[]
    for m in re.finditer(r'INSERT INTO '+table+r'\s*\(([^)]+)\)\s*VALUES\s*(.*?);',text,re.S|re.I):
        cols=[c.strip() for c in m[1].split(',')]
        for values in re.findall(r'\(([^()]*)\)',m[2]):
            values=re.sub(r'\bTRUE\b','True',values,flags=re.I);values=re.sub(r'\bFALSE\b','False',values,flags=re.I);values=re.sub(r'\bNULL\b','None',values,flags=re.I)
            out.append(dict(zip(cols,ast.literal_eval('('+values+',)'))))
    return out

class DemoRepository:
    demo=True
    permitted=staticmethod(MySQLRepository.permitted)
    _entity=MySQLRepository._entity
    def __init__(self):
        self.lock=threading.RLock();self.db=sqlite3.connect(':memory:',check_same_thread=False);self.db.row_factory=sqlite3.Row
        self.history=[];self.rejections=[];self.demo_date='2026-12-14'
        self.db.executescript('''
        CREATE TABLE Volunteer(VolunteerID INTEGER PRIMARY KEY AUTOINCREMENT,VolunteerName VARCHAR(100) NOT NULL,VolunteerPhoneNumber VARCHAR(25) NOT NULL,VolunteerEmail VARCHAR(100) NOT NULL,BackgroundCheck INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE Event(EventID INTEGER PRIMARY KEY AUTOINCREMENT,EventName VARCHAR(150) NOT NULL,EventDate DATE NOT NULL,CoordinatorID INT NOT NULL);
        CREATE TABLE Shift(ShiftID INTEGER PRIMARY KEY AUTOINCREMENT,EventID INT NOT NULL,ShiftRole VARCHAR(100) NOT NULL,Capacity INT NOT NULL,StartDateTime DATETIME NOT NULL,EndDateTime DATETIME NOT NULL);
        CREATE TABLE VolunteerShift(VolunteerID INT NOT NULL,ShiftID INT NOT NULL,StatusName VARCHAR(40) NOT NULL DEFAULT 'Scheduled',CheckInTime DATETIME,CheckOutTime DATETIME,ApprovedBy INT,ApprovedAt DATETIME,PRIMARY KEY(VolunteerID,ShiftID));
        CREATE TABLE VolunteerHours(VolunteerID INT NOT NULL,ShiftID INT NOT NULL,HoursWorked NUMERIC NOT NULL,PRIMARY KEY(VolunteerID,ShiftID));
        CREATE TABLE Skill(SkillCode INTEGER PRIMARY KEY AUTOINCREMENT,SkillName VARCHAR(50) NOT NULL,SkillDescription VARCHAR(100) NOT NULL);
        CREATE TABLE VolunteerSkill(VolunteerID INT NOT NULL,SkillCode INT NOT NULL,PRIMARY KEY(VolunteerID,SkillCode));
        CREATE TABLE StaffMember(StaffID INTEGER PRIMARY KEY AUTOINCREMENT,StaffName VARCHAR(100) NOT NULL,StaffRole VARCHAR(20) NOT NULL,DbUsername VARCHAR(32) NOT NULL);
        CREATE TABLE IndicatorValue(IndicatorName VARCHAR(40) NOT NULL,ValueCode VARCHAR(40) NOT NULL,Description VARCHAR(100) NOT NULL,DisplayOrder INT NOT NULL,IsActive INT NOT NULL DEFAULT 1,PRIMARY KEY(IndicatorName,ValueCode));
        ''')
        self.statuses=reference_rows('AssignmentStatus');self.transitions=reference_rows('AssignmentTransition')
        self.entitlements=reference_rows('RoleEntitlement')
        self.entitlements += [dict(StaffRole='Manager',AssetName=n,Permission='SELECT',Scope='ALL') for n in ['v_AuditTrail','AuditRejectedAttempt']]
        self.indicators=reference_rows('IndicatorValue')
        for row in self.indicators:self.db.execute('INSERT INTO IndicatorValue VALUES (?,?,?,?,1)',tuple(row[k] for k in ['IndicatorName','ValueCode','Description','DisplayOrder']))
        self.people={'demo_manager':dict(StaffID=1,StaffName='Alex Morgan',StaffRole='Manager',DbUsername='demo_manager'),
                     'demo_coordinator':dict(StaffID=2,StaffName='Jordan Rivera',StaffRole='Event Coordinator',DbUsername='demo_coordinator'),
                     'demo_staff':dict(StaffID=3,StaffName='Sam Chen',StaffRole='Staff Member',DbUsername='demo_staff')}
        for p in self.people.values():self.db.execute('INSERT INTO StaffMember VALUES (?,?,?,?)',tuple(p.values()))
        for i in range(1,126):
            self.db.execute('INSERT INTO Volunteer VALUES (?,?,?,?,?)',(i,f'Volunteer {i:03}',f'555-{i:04}',f'volunteer{i}@example.invalid',int(i%7!=0)))
        self.db.execute("INSERT INTO Event VALUES (1,'Neighborhood food drive','2026-12-14',2),(2,'Community garden','2026-12-15',2)")
        for i,(start,end,cap) in enumerate([(9,12,10),(12,15,12),(15,18,8)],1):
            self.db.execute('INSERT INTO Shift VALUES (?,?,?,?,?,?)',(i,1,'SORTING',cap,f'2026-12-14 {start:02}:00:00',f'2026-12-14 {end:02}:00:00'))
        self.db.execute("INSERT INTO Skill VALUES (1,'First aid','Basic first aid'),(2,'Driving','Transport supplies')")
        self.db.execute('INSERT INTO VolunteerSkill VALUES (1,1),(2,2)')
        for v in range(1,7):
            self.db.execute('INSERT INTO VolunteerShift(VolunteerID,ShiftID) VALUES (?,1)',(v,))
        self.db.execute("UPDATE VolunteerShift SET StatusName='Completed',CheckInTime='2026-12-14 09:00:00',CheckOutTime='2026-12-14 12:00:00' WHERE VolunteerID IN(1,2)")
        self.db.execute("UPDATE VolunteerShift SET StatusName='In-Progress',CheckInTime='2026-12-14 09:00:00' WHERE VolunteerID=3")
        self.db.commit()
        labels={'Volunteer':'Volunteers','Event':'Events','Shift':'Shifts','VolunteerShift':'Assignments','VolunteerHours':'Approved hours','Skill':'Skills','VolunteerSkill':'Volunteer skills','StaffMember':'Staff','IndicatorValue':'Reference values'}
        self.entities=[dict(EntityName=n,Label=label,Description=label,DisplayOrder=i,AllowCreate=n not in ['VolunteerShift','VolunteerHours'],AllowUpdate=n not in ['VolunteerShift','VolunteerHours','VolunteerSkill']) for i,(n,label) in enumerate(labels.items())]
        self.fields=[]
        for e in self.entities:
            cols=self.db.execute('PRAGMA table_info('+e['EntityName']+')').fetchall();keys=[c for c in cols if c['pk']]
            for c in cols:
                n=c['name'];t=c['type'];generated=len(keys)==1 and c['pk'] and 'INTEGER'==t
                kind='number' if 'INT' in t or 'NUM' in t else 'date' if t=='DATE' else 'datetime-local' if t=='DATETIME' else 'text'
                if n in ['BackgroundCheck','IsActive']:kind='checkbox'
                if n.endswith('Email'):kind='email'
                domain={'ShiftRole':'SHIFT_ROLE','StatusName':'ASSIGNMENT_STATUS','StaffRole':'STAFF_ROLE','SkillCode':'SKILL'}.get(n)
                lookup={'VolunteerID':'Volunteer','ShiftID':'Shift','EventID':'Event','CoordinatorID':'StaffMember'}.get(n)
                maxlen=re.search(r'\((\d+)\)',t)
                self.fields.append(dict(EntityName=e['EntityName'],FieldName=n,Label=re.sub(r'([a-z])([A-Z])',r'\1 \2',n),InputType=kind,IsRequired=bool(c['notnull']),IsKey=bool(c['pk']),IsGenerated=bool(generated),IsWritable=n not in ['ApprovedBy','ApprovedAt','HoursWorked'],MaxLength=int(maxlen[1]) if maxlen else None,DomainName=domain,LookupEntity=lookup,DisplayOrder=c['cid'],MinValue=1 if n=='Capacity' else None))
        self._history('VolunteerShift',dict(VolunteerID=1,ShiftID=1),'StatusName',None,'Completed','demo_coordinator')
    def bootstrap(self,credentials):
        if credentials['username'] not in self.people or credentials['password']!='demo':raise AppError('Preview sign-in failed. Use a preview button.','forbidden',403)
        person=dict(self.people[credentials['username']]);person['DatabaseActor']=person['DbUsername']+'@preview';person['ActiveRoles']='Preview'
        ent=[dict(e,Scope=e.get('Scope','ALL')) for e in self.entitlements if e['StaffRole']==person['StaffRole']]
        names={e['AssetName'] for e in ent if e['Permission']=='SELECT'}
        return dict(person=person,entitlements=ent,entities=[e for e in self.entities if e['EntityName'] in names],fields=[f for f in self.fields if f['EntityName'] in names],statuses=self.statuses,transitions=[t for t in self.transitions if t['StaffRole']==person['StaffRole']],demo=True,date_hint=self.demo_date)
    def rows(self,credentials,meta,entity,args):
        _,fields=self._entity(meta,entity);limit,offset=pagination(args);where=[];params=[]
        names={f['FieldName'] for f in fields}
        for arg,col in [('volunteer_id','VolunteerID'),('shift_id','ShiftID'),('event_id','EventID'),('status','StatusName')]:
            if args.get(arg) and col in names:where.append('b."'+col+'"=?');params.append(args[arg])
        if args.get('q'):
            cols=[f['FieldName'] for f in fields if f['InputType'] in ['text','email']]
            if cols:where.append('('+' OR '.join('b."'+c+'" LIKE ?' for c in cols)+')');params+=['%'+args['q']+'%']*len(cols)
        if args.get('pending')=='1' and entity=='VolunteerShift':where.append('b.CheckOutTime IS NOT NULL AND b.ApprovedAt IS NULL')
        if args.get('uncleared')=='1' and entity=='Volunteer':where.append('b.BackgroundCheck=0')
        source='"'+entity+'" b'
        if args.get('date'):
            if entity in ['VolunteerShift','VolunteerHours']:source+=' JOIN Shift sh ON sh.ShiftID=b.ShiftID';where.append('DATE(sh.StartDateTime)=?');params.append(args['date'])
            elif entity in ['Event','Shift']:where.append('DATE(b.'+('EventDate' if entity=='Event' else 'StartDateTime')+')=?');params.append(args['date'])
        clause=' WHERE '+' AND '.join(where) if where else '';keys=','.join('b."'+f['FieldName']+'"' for f in fields if f['IsKey'])
        with self.lock:
            total=self.db.execute('SELECT COUNT(*) FROM '+source+clause,params).fetchone()[0]
            rows=[dict(r) for r in self.db.execute('SELECT b.* FROM '+source+clause+' ORDER BY '+keys+' LIMIT ? OFFSET ?',params+[limit,offset])]
        if entity=='VolunteerShift':
            for row in rows:
                row['VolunteerName']=self.db.execute('SELECT VolunteerName FROM Volunteer WHERE VolunteerID=?',(row['VolunteerID'],)).fetchone()[0]
                row['EventName']='Neighborhood food drive';row['CoordinatorID']=2
        return dict(rows=rows,total=total,limit=limit,offset=offset,columns=[f['FieldName'] for f in fields]+(['VolunteerName','EventName'] if entity=='VolunteerShift' else []))
    def options(self,credentials,meta,domain,q=''):
        if domain=='ASSIGNMENT_STATUS':rows=[dict(ValueCode=s['StatusName'],Description=s['StatusName'],IsActive=True) for s in self.statuses]
        elif domain=='STAFF_ROLE':rows=[dict(ValueCode=p['StaffRole'],Description=p['StaffRole'],IsActive=True) for p in self.people.values()]
        elif domain=='SKILL':rows=[dict(ValueCode=str(r[0]),Description=r[1],IsActive=True) for r in self.db.execute('SELECT SkillCode,SkillName FROM Skill')]
        else:rows=[dict(ValueCode=r['ValueCode'],Description=r['Description'],IsActive=r['IsActive']) for r in self.db.execute('SELECT * FROM IndicatorValue WHERE IndicatorName=? AND IsActive=1 ORDER BY DisplayOrder',(domain,))]
        return [r for r in rows if q.lower() in r['Description'].lower()][:100]
    def dashboard(self,credentials,meta,day):
        events=self.db.execute('SELECT COUNT(*) FROM Event WHERE EventDate=?',(day,)).fetchone()[0]
        shifts=self.db.execute('SELECT * FROM Shift WHERE DATE(StartDateTime)=?',(day,)).fetchall();ids=[s['ShiftID'] for s in shifts]
        assignments=[dict(r) for r in self.db.execute('SELECT * FROM VolunteerShift') if r['ShiftID'] in ids]
        metrics=dict(events=events,shifts=len(shifts),assignments=len(assignments),pending=sum(r['CheckOutTime'] is not None and r['ApprovedAt'] is None for r in assignments),uncleared=self.db.execute('SELECT COUNT(*) FROM Volunteer WHERE BackgroundCheck=0').fetchone()[0])
        if self.permitted(meta,'VolunteerHours','SELECT'):metrics['approved_hours']=sum(r['HoursWorked'] for r in self.db.execute('SELECT * FROM VolunteerHours') if r['ShiftID'] in ids)
        holding={s['StatusName'] for s in self.statuses if s['HoldSeat']}
        capacity=[dict(ShiftID=s['ShiftID'],EventName='Neighborhood food drive',ShiftRole=s['ShiftRole'],Capacity=s['Capacity'],Assigned=sum(a['ShiftID']==s['ShiftID'] and a['StatusName'] in holding for a in assignments),Remaining=s['Capacity']-sum(a['ShiftID']==s['ShiftID'] and a['StatusName'] in holding for a in assignments)) for s in shifts]
        return dict(date=day,metrics=metrics,capacity=capacity)
    def _history(self,entity,key,attribute,old,new,user):
        self.history.insert(0,dict(EntityName=entity,RecordKey=json.dumps(key),VersionId=len(self.history)+1,ChangedAt=datetime.utcnow().isoformat(' '),RequestId='preview-'+str(len(self.history)),SystemActor=user+'@preview',HumanActor=user,Operation='UPDATE',AttributeName=attribute,OldValue=json.dumps(old),NewValue=json.dumps(new)))
    def save(self,credentials,meta,entity,key,values):
        e,fields=self._entity(meta,entity);key=validate_key(fields,key);creating=not key
        if not e['AllowCreate' if creating else 'AllowUpdate'] or not self.permitted(meta,entity,'INSERT' if creating else 'UPDATE'):raise AppError('You cannot change this resource.','forbidden',403)
        values=validate_values(fields,values,creating)
        try:
            with self.lock:
                if creating:
                    names=','.join('"'+k+'"' for k in values);cur=self.db.execute('INSERT INTO "'+entity+'" ('+names+') VALUES ('+','.join('?' for v in values)+')',list(values.values()));key={next(f['FieldName'] for f in fields if f['IsKey']):cur.lastrowid}
                else:self.db.execute('UPDATE "'+entity+'" SET '+','.join('"'+k+'"=?' for k in values)+' WHERE '+' AND '.join('"'+k+'"=?' for k in key),list(values.values())+list(key.values()))
                self.db.commit()
                for k,v in values.items():self._history(entity,key,k,None,v,credentials['username'])
        except sqlite3.Error as exc:raise AppError(str(exc),'conflict',409)
        return dict(message='Preview record saved.',warnings=[])
    def assignment(self,credentials,meta,data):
        if not self.permitted(meta,'SaveAssignment','EXECUTE'):raise AppError('You cannot change assignments.','forbidden',403)
        try:
            v=int(data.get('volunteer_id',0));s=int(data.get('shift_id',0));vol=self.db.execute('SELECT * FROM Volunteer WHERE VolunteerID=?',(v,)).fetchone();shift=self.db.execute('SELECT * FROM Shift WHERE ShiftID=?',(s,)).fetchone()
            if not vol or not shift:raise AppError('Not_found: volunteer or shift does not exist.','not_found',404)
            row=self.db.execute('SELECT * FROM VolunteerShift WHERE VolunteerID=? AND ShiftID=?',(v,s)).fetchone()
            if not row:
                if not vol['BackgroundCheck']:raise AppError('Conflict: background check is not verified.','conflict',409)
                initial=next(x['StatusName'] for x in self.statuses if x['IsInitial'])
                self.db.execute('INSERT INTO VolunteerShift(VolunteerID,ShiftID,StatusName) VALUES (?,?,?)',(v,s,initial));target=initial
            else:
                if row['ApprovedAt']:raise AppError('Conflict: approved attendance cannot be changed.','conflict',409)
                cin=data.get('check_in') or row['CheckInTime'];cout=data.get('check_out') or row['CheckOutTime'];target=data.get('status') or row['StatusName']
                if cout:target=next(x['StatusName'] for x in self.statuses if x['SetByEvent']=='CHECK_OUT')
                elif cin:target=next(x['StatusName'] for x in self.statuses if x['SetByEvent']=='CHECK_IN')
                if target!=row['StatusName'] and not any(t['FromStatus']==row['StatusName'] and t['ToStatus']==target for t in meta['transitions']):raise AppError('Conflict: transition not permitted.','conflict',409)
                self.db.execute('UPDATE VolunteerShift SET StatusName=?,CheckInTime=?,CheckOutTime=? WHERE VolunteerID=? AND ShiftID=?',(target,cin,cout,v,s))
            self.db.commit();self._history('VolunteerShift',dict(VolunteerID=v,ShiftID=s),'StatusName',row['StatusName'] if row else None,target,credentials['username'])
            return dict(message='Preview assignment saved.',warnings=[])
        except AppError as exc:
            self.db.rollback();self.rejections.insert(0,dict(AttemptID=len(self.rejections)+1,AttemptedAt=datetime.utcnow().isoformat(' '),EntityName='VolunteerShift',RecordKey=json.dumps(dict(VolunteerID=data.get('volunteer_id'),ShiftID=data.get('shift_id'))),SystemActor=credentials['username'],HumanActor=credentials['username'],ActionName='SaveAssignment',ErrorMessage=exc.message,AttemptedValues=json.dumps(data)));raise
    def approve(self,credentials,meta,data):
        if not self.permitted(meta,'ApproveHours','EXECUTE'):raise AppError('Forbidden: cannot approve.','forbidden',403)
        v=int(data['volunteer_id']);s=int(data['shift_id']);row=self.db.execute('SELECT * FROM VolunteerShift WHERE VolunteerID=? AND ShiftID=?',(v,s)).fetchone()
        if not row or not row['CheckOutTime']:raise AppError('Conflict: completed attendance is required.','conflict',409)
        if row['ApprovedAt']:raise AppError('Conflict: already approved.','conflict',409)
        hours=round((datetime.fromisoformat(row['CheckOutTime'])-datetime.fromisoformat(row['CheckInTime'])).total_seconds()/3600,2)
        if hours<=0:raise AppError('Invalid: attendance is too short.')
        self.db.execute('UPDATE VolunteerShift SET ApprovedBy=?,ApprovedAt=? WHERE VolunteerID=? AND ShiftID=?',(meta['person']['StaffID'],datetime.utcnow().isoformat(' '),v,s));self.db.execute('INSERT INTO VolunteerHours VALUES (?,?,?)',(v,s,hours));self.db.commit()
        self._history('VolunteerShift',dict(VolunteerID=v,ShiftID=s),'ApprovedAt',None,datetime.utcnow().isoformat(' '),credentials['username'])
        return dict(message=f'Preview approved {hours:.2f} hours.',warnings=[])
    def audit(self,credentials,meta,args):
        if meta['person']['StaffRole']!='Manager':raise AppError('Audit access is restricted.','forbidden',403)
        limit,offset=pagination(args);rows=self.rejections if args.get('rejected')=='1' else self.history
        if args.get('entity'):rows=[r for r in rows if r['EntityName']==args['entity']]
        if args.get('key'):
            try:key=json.loads(args['key'])
            except ValueError:raise AppError('Record key must be JSON.')
            rows=[r for r in rows if json.loads(r['RecordKey'])==key]
        return dict(rows=rows[offset:offset+limit],has_more=len(rows)>offset+limit,next_cursor=None,limit=limit)
    def report(self,credentials,meta,number,args):
        if number==10:return self.audit(credentials,meta,args)
        entity={1:'Volunteer',2:'VolunteerShift',3:'Shift',4:'VolunteerShift',5:'VolunteerHours',6:'Event',7:'VolunteerSkill',8:'Volunteer',9:'VolunteerShift'}[number]
        values=dict(args)
        if number==4:values['pending']='1'
        if number==8:values['uncleared']='1'
        return self.rows(credentials,meta,entity,values)
