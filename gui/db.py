"""MySQL adapter: the browser never sends SQL or an actor/staff ID."""
from contextlib import contextmanager
from datetime import date, datetime, timedelta
from decimal import Decimal
import json
import math
import os
import re
import pymysql

class AppError(Exception):
    def __init__(self,message,kind='invalid',status=400):
        super().__init__(message);self.message=message;self.kind=kind;self.status=status


def ident(value):
    if not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*',str(value)):
        raise AppError('Invalid field or entity name.')
    return '`'+value+'`'


def json_value(value):
    if isinstance(value,(date,datetime)):return value.isoformat(sep=' ') if isinstance(value,datetime) else value.isoformat()
    if isinstance(value,Decimal):return float(value)
    if isinstance(value,bytes):return value.decode('utf8','replace')
    raise TypeError(type(value).__name__)


def clean(value):
    return json.loads(json.dumps(value,default=json_value))


def pagination(args):
    try:limit=int(args.get('limit',25));offset=int(args.get('offset',0))
    except (TypeError,ValueError):raise AppError('Page size and offset must be whole numbers.')
    if not 1<=limit<=100 or not 0<=offset<=10000000:raise AppError('Page size must be 1–100 and offset must be nonnegative.')
    return limit,offset


def validate_values(fields,values,creating):
    if not isinstance(values,dict):raise AppError('Values must be an object.')
    allowed={f['FieldName']:f for f in fields if f['IsWritable'] and not f['IsGenerated'] and (creating or not f['IsKey'])}
    unknown=set(values)-set(allowed)
    if unknown:raise AppError('Unknown or protected fields: '+', '.join(sorted(unknown)))
    out={}
    for name,f in allowed.items():
        if name not in values:
            if creating and f['IsRequired']:raise AppError(f"{f['Label']} is required.")
            continue
        value=values[name]
        if value=='' and f['InputType']!='checkbox':value=None
        if f['IsRequired'] and value is None:raise AppError(f"{f['Label']} is required.")
        if value is not None:
            if f['InputType']=='number':
                try:value=float(value) if '.' in str(value) else int(value)
                except (ValueError,TypeError):raise AppError(f"{f['Label']} must be a number.")
                if not math.isfinite(value):raise AppError(f"{f['Label']} must be a finite number.")
                if f.get('MinValue') is not None and value<float(f['MinValue']):raise AppError(f"{f['Label']} must be at least {f['MinValue']}.")
            elif f['InputType']=='checkbox':
                if value not in [0,1,True,False]:raise AppError(f"{f['Label']} must be yes or no.")
                value=int(bool(value))
            elif f['InputType'] in ['date','datetime-local']:
                try:
                    if f['InputType']=='date':date.fromisoformat(value)
                    else:datetime.fromisoformat(value)
                except (ValueError,TypeError):raise AppError(f"{f['Label']} has an invalid date or time.")
                value=value.replace('T',' ')
            if f.get('MaxLength') and len(str(value))>f['MaxLength']:raise AppError(f"{f['Label']} exceeds {f['MaxLength']} characters.")
        out[name]=value
    if not out:raise AppError('Enter at least one field to save.')
    return out

def validate_key(fields,key):
    if not isinstance(key,dict):raise AppError('Record key must be an object.')
    if key:
        expected={f['FieldName'] for f in fields if f['IsKey']}
        if set(key)!=expected or any(v is None or isinstance(v,(dict,list)) for v in key.values()):
            raise AppError('The complete primary key is required.')
    return key

class MySQLRepository:
    demo=False
    def __init__(self):
        self.host=os.environ.get('GUI_MYSQL_HOST','127.0.0.1')
        self.port=int(os.environ.get('GUI_MYSQL_PORT','3306'))
        self.database=os.environ.get('GUI_MYSQL_DATABASE','volunteer_db')
        self.socket=os.environ.get('GUI_MYSQL_SOCKET')
        self.ca=os.environ.get('GUI_MYSQL_SSL_CA')
        if self.host not in ['127.0.0.1','localhost','::1'] and not self.ca:
            raise RuntimeError('Remote MySQL requires GUI_MYSQL_SSL_CA for certificate verification.')
    @contextmanager
    def connect(self,credentials):
        options=dict(host=self.host,port=self.port,database=self.database,
                     user=credentials['username'],password=credentials['password'],
                     charset='utf8mb4',autocommit=True,cursorclass=pymysql.cursors.DictCursor,
                     connect_timeout=8,read_timeout=30,write_timeout=30,
                     init_command="SET SESSION time_zone='+00:00', group_concat_max_len=65535, sql_quote_show_create=1",
                     program_name='Volunteer GUI')
        if self.socket:options['unix_socket']=self.socket
        if self.ca:options.update(ssl_ca=self.ca,ssl_verify_cert=True,ssl_verify_identity=True)
        conn=pymysql.connect(**options)
        try:yield conn
        finally:conn.close()
    def query(self,credentials,sql,params=()):
        with self.connect(credentials) as conn:
            with conn.cursor() as cur:cur.execute(sql,params);return clean(cur.fetchall())
    def call(self,credentials,name,params=()):
        if name not in ['GuiSession','GuiSaveRecord','SaveAssignment','ApproveHours']:raise AppError('Unknown operation.')
        with self.connect(credentials) as conn:
            with conn.cursor() as cur:
                cur.callproc(name,params);sets=[]
                while True:
                    if cur.description:sets.append(clean(cur.fetchall()))
                    if not cur.nextset():break
                cur.execute('SHOW WARNINGS');warnings=[r['Message'] for r in cur.fetchall() if r['Level']=='Warning']
                return sets,warnings
    def bootstrap(self,credentials):
        sets,_=self.call(credentials,'GuiSession')
        if len(sets)!=6 or not sets[0]:raise AppError('GUI database extension is missing or incompatible. Run gui/install.sh.','critical',503)
        person=sets[0][0]
        active=self.query(credentials,'SELECT CURRENT_ROLE() AS ActiveRoles')[0]['ActiveRoles']
        if person.get('MysqlRole') not in re.findall(r'`([^`]+)`@',active):
            raise AppError('Your business role is not active in MySQL. Ask the administrator to set your default role.','forbidden',403)
        person['ActiveRoles']=active
        return dict(person=person,entitlements=sets[1],entities=sets[2],fields=sets[3],statuses=sets[4],transitions=sets[5],demo=False)
    def _entity(self,meta,entity):
        e=next((e for e in meta['entities'] if e['EntityName']==entity),None)
        if not e:raise AppError('You cannot view this resource.','forbidden',403)
        return e,[f for f in meta['fields'] if f['EntityName']==entity]
    @staticmethod
    def permitted(meta,asset,permission):
        return any(e['AssetName']==asset and e['Permission']==permission for e in meta['entitlements'])
    def rows(self,credentials,meta,entity,args):
        _,fields=self._entity(meta,entity);limit,offset=pagination(args)
        source=ident(entity)+' b';projection='b.*';clauses=[];params=[]
        if entity=='VolunteerShift':
            source+=' JOIN Shift sh ON sh.ShiftID=b.ShiftID JOIN Event ev ON ev.EventID=sh.EventID JOIN Volunteer vv ON vv.VolunteerID=b.VolunteerID'
            projection+=',sh.EventID,ev.CoordinatorID,ev.EventName,vv.VolunteerName,sh.ShiftRole'
        q=str(args.get('q','')).strip()[:200]
        if q:
            search=[f for f in fields if f['InputType'] in ['text','email']]
            if search:
                clauses.append('('+' OR '.join('b.'+ident(f['FieldName'])+' LIKE %s' for f in search)+')');params.extend(['%'+q+'%']*len(search))
        names={f['FieldName'] for f in fields}
        for arg,col in [('volunteer_id','VolunteerID'),('shift_id','ShiftID'),('event_id','EventID'),('status','StatusName')]:
            if args.get(arg) not in [None,''] and col in names:clauses.append('b.'+ident(col)+'=%s');params.append(args[arg])
        day=args.get('date')
        if day:
            try:day=date.fromisoformat(day)
            except ValueError:raise AppError('Choose a valid date.')
            if entity in ['VolunteerShift','VolunteerHours']:
                if entity=='VolunteerHours':source+=' JOIN Shift sh ON sh.ShiftID=b.ShiftID'
                clauses.append('sh.StartDateTime >= %s AND sh.StartDateTime < %s')
                params.extend([day,day+timedelta(days=1)])
            elif entity in ['Event','Shift']:
                col='EventDate' if entity=='Event' else 'StartDateTime';clauses.append('b.'+ident(col)+' >= %s AND b.'+ident(col)+' < %s');params.extend([day,day+timedelta(days=1)])
        if args.get('pending')=='1' and entity=='VolunteerShift':clauses.append('b.CheckOutTime IS NOT NULL AND b.ApprovedAt IS NULL')
        if args.get('uncleared')=='1' and entity=='Volunteer':clauses.append('b.BackgroundCheck=FALSE')
        where=' WHERE '+' AND '.join(clauses) if clauses else ''
        keys=[f['FieldName'] for f in fields if f['IsKey']]
        order=', '.join('b.'+ident(k) for k in keys)
        total=self.query(credentials,'SELECT COUNT(*) AS Total FROM '+source+where,tuple(params))[0]['Total']
        result=self.query(credentials,'SELECT '+projection+' FROM '+source+where+' ORDER BY '+order+' LIMIT %s OFFSET %s',tuple(params+[limit,offset]))
        return dict(rows=result,total=total,limit=limit,offset=offset,columns=[f['FieldName'] for f in fields]+(['VolunteerName','EventName'] if entity=='VolunteerShift' else []))
    def options(self,credentials,meta,domain,q=''):
        # Coded domains come from the existing generic reference view, not literals.
        return self.query(credentials,'SELECT ValueCode,Description,IsActive FROM v_IndicatorValues WHERE IndicatorName=%s AND IsActive=TRUE AND (%s=\'\' OR Description LIKE %s) ORDER BY DisplayOrder,ValueCode LIMIT 100',(domain,q,'%'+q+'%'))
    def dashboard(self,credentials,meta,day):
        try:d=date.fromisoformat(day)
        except ValueError:raise AppError('Choose a valid dashboard date.')
        bound=(d,d+timedelta(days=1))
        count=lambda sql:self.query(credentials,sql,bound)[0]['n']
        metrics={
            'events':count('SELECT COUNT(*) n FROM Event WHERE EventDate >= %s AND EventDate < %s'),
            'shifts':count('SELECT COUNT(*) n FROM Shift WHERE StartDateTime >= %s AND StartDateTime < %s'),
            'assignments':count('SELECT COUNT(*) n FROM VolunteerShift vs JOIN Shift s ON s.ShiftID=vs.ShiftID WHERE s.StartDateTime >= %s AND s.StartDateTime < %s'),
            'pending':count('SELECT COUNT(*) n FROM VolunteerShift vs JOIN Shift s ON s.ShiftID=vs.ShiftID WHERE s.StartDateTime >= %s AND s.StartDateTime < %s AND vs.CheckOutTime IS NOT NULL AND vs.ApprovedAt IS NULL'),
            'uncleared':self.query(credentials,'SELECT COUNT(*) n FROM Volunteer WHERE BackgroundCheck=FALSE')[0]['n']}
        if self.permitted(meta,'VolunteerHours','SELECT'):
            metrics['approved_hours']=self.query(credentials,'SELECT COALESCE(SUM(vh.HoursWorked),0) n FROM VolunteerHours vh JOIN Shift s ON s.ShiftID=vh.ShiftID WHERE s.StartDateTime >= %s AND s.StartDateTime < %s',bound)[0]['n']
        capacity=self.query(credentials,'''SELECT s.ShiftID,e.EventName,s.ShiftRole,s.Capacity,
            COUNT(CASE WHEN st.HoldSeat THEN 1 END) AS Assigned,
            s.Capacity-COUNT(CASE WHEN st.HoldSeat THEN 1 END) AS Remaining
            FROM Shift s JOIN Event e ON e.EventID=s.EventID
            LEFT JOIN VolunteerShift vs ON vs.ShiftID=s.ShiftID LEFT JOIN AssignmentStatus st ON st.StatusName=vs.StatusName
            WHERE s.StartDateTime >= %s AND s.StartDateTime < %s
            GROUP BY s.ShiftID,e.EventName,s.ShiftRole,s.Capacity ORDER BY s.ShiftID LIMIT 8''',bound)
        return dict(date=day,metrics=metrics,capacity=capacity)
    def save(self,credentials,meta,entity,key,values):
        e,fields=self._entity(meta,entity);key=validate_key(fields,key);creating=not key
        if not e['AllowCreate' if creating else 'AllowUpdate'] or not self.permitted(meta,entity,'INSERT' if creating else 'UPDATE'):
            raise AppError('You cannot change this resource.','forbidden',403)
        values=validate_values(fields,values,creating)
        sets,warnings=self.call(credentials,'GuiSaveRecord',(entity,json.dumps(key),json.dumps(values)))
        return dict(result=sets[0] if sets else [],warnings=warnings,message='Record saved.')
    def assignment(self,credentials,meta,data):
        if not self.permitted(meta,'SaveAssignment','EXECUTE'):raise AppError('You cannot change assignments.','forbidden',403)
        try:v=int(data['volunteer_id']);s=int(data['shift_id'])
        except (KeyError,ValueError,TypeError):raise AppError('Choose a volunteer and shift.')
        params=[v,s,data.get('status') or None,data.get('check_in') or None,data.get('check_out') or None]
        for i in [3,4]:
            if params[i]:
                try:params[i]=datetime.fromisoformat(params[i]).strftime('%Y-%m-%d %H:%M:%S')
                except (ValueError,TypeError):raise AppError('Attendance time is invalid.')
        sets,warnings=self.call(credentials,'SaveAssignment',params)
        return dict(result=sets[0] if sets else [],warnings=warnings,message='Assignment saved.')
    def approve(self,credentials,meta,data):
        if not self.permitted(meta,'ApproveHours','EXECUTE'):raise AppError('You cannot approve hours.','forbidden',403)
        try:params=(int(data['volunteer_id']),int(data['shift_id']))
        except (KeyError,ValueError,TypeError):raise AppError('Choose an assignment.')
        sets,warnings=self.call(credentials,'ApproveHours',params)
        return dict(result=sets[0] if sets else [],warnings=warnings,message='Hours approved.')
    def audit(self,credentials,meta,args):
        rejected=args.get('rejected')=='1';asset='AuditRejectedAttempt' if rejected else 'v_AuditTrail'
        if not self.permitted(meta,asset,'SELECT'):raise AppError('Audit history is restricted to Managers.','forbidden',403)
        limit,offset=pagination(args);where=[];params=[]
        if args.get('entity'):where.append('EntityName=%s');params.append(args['entity'])
        if args.get('key'):
            try:key=json.loads(args['key'])
            except ValueError:raise AppError('Record key must be a JSON object.')
            if not isinstance(key,dict):raise AppError('Record key must be a JSON object.')
            # MySQL JSON normalizes object ordering/spacing, matching generated key text.
            where.append('RecordKey=CAST(CAST(%s AS JSON) AS CHAR)');params.append(json.dumps(key))
        if args.get('request_id'):where.append(('RequestID' if rejected else 'RequestId')+'=%s');params.append(args['request_id'])
        for arg,col,op in [('start','AttemptedAt' if rejected else 'ChangedAt','>='),('end','AttemptedAt' if rejected else 'ChangedAt','<')]:
            if args.get(arg):
                try:value=datetime.fromisoformat(args[arg])
                except ValueError:raise AppError('Audit time filters are invalid.')
                where.append(col+op+'%s');params.append(value)
        cursor=None
        if args.get('cursor'):
            try:cursor=json.loads(args['cursor'])
            except ValueError:raise AppError('Invalid history cursor.')
            required=['AttemptedAt','AttemptID'] if rejected else ['ChangedAt','EntityName','VersionId','AttributeName']
            if not isinstance(cursor,dict) or any(k not in cursor for k in required):raise AppError('Invalid history cursor.')
            cols='('+','.join(required)+')';where.append(cols+' < ('+','.join(['%s']*len(required))+')');params.extend([cursor[k] for k in required])
        order='AttemptedAt DESC,AttemptID DESC' if rejected else 'ChangedAt DESC,EntityName DESC,VersionId DESC,AttributeName DESC'
        sql='SELECT * FROM '+ident(asset)+(' WHERE '+' AND '.join(where) if where else '')+' ORDER BY '+order+' LIMIT %s'
        result=self.query(credentials,sql,tuple(params+[limit+1]));more=len(result)>limit;result=result[:limit]
        keys=['AttemptedAt','AttemptID'] if rejected else ['ChangedAt','EntityName','VersionId','AttributeName']
        return dict(rows=result,has_more=more,next_cursor={k:result[-1][k] for k in keys} if more else None,limit=limit)
    def report(self,credentials,meta,number,args):
        number=int(number)
        if number not in range(1,11):raise AppError('Report not found.','not_found',404)
        if number==10 and not self.permitted(meta,'v_AuditTrail','SELECT'):raise AppError('Audit reports are restricted.','forbidden',403)
        if number in [4,5,6] and not self.permitted(meta,'VolunteerHours','SELECT'):raise AppError('Approved-hours reports are restricted.','forbidden',403)
        if number==10:return self.audit(credentials,meta,args)
        from pathlib import Path
        path=next((Path(__file__).resolve().parents[1]/'volunteer_DB/05_reports').glob(f'{number:02}_*.sql'))
        sql='\n'.join(line for line in path.read_text().splitlines() if not line.strip().upper().startswith('USE ')).strip().rstrip(';')
        limit,offset=pagination(args)
        names=['event_id','shift_id','coordinator_id','start_date','end_date','skill_code']
        with self.connect(credentials) as conn:
            with conn.cursor() as cur:
                for name in names:cur.execute('SET @report_'+name+'=%s',(args.get(name) or None,))
                cur.execute('SELECT COUNT(*) AS Total FROM ('+sql+') report_rows');total=cur.fetchone()['Total']
                cur.execute('SELECT * FROM ('+sql+') report_rows ORDER BY 1 LIMIT %s OFFSET %s',(limit,offset));result=clean(cur.fetchall())
                return dict(rows=result,total=total,limit=limit,offset=offset)
