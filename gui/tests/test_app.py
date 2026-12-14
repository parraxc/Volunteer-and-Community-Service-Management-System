import pytest
from gui.app import create_app
from gui.demo import DemoRepository
from gui.db import AppError,MySQLRepository,pagination,validate_key,validate_values

@pytest.fixture
def client():
    app=create_app(DemoRepository());app.config['TESTING']=True
    return app.test_client()

def login(client,role='manager'):
    token=client.get('/api/session').json['csrf']
    result=client.post('/api/login',json={'username':'demo_'+role,'password':'demo'},headers={'X-CSRF-Token':token})
    assert result.status_code==200
    return {'X-CSRF-Token':result.json['csrf']}

def test_auth_csrf_logout(client):
    assert client.get('/api/dashboard').status_code==401
    assert client.post('/api/login',json={}).status_code==403
    headers=login(client)
    assert 'demo' not in str(client.get_cookie('session').value)
    assert 'password' not in client.get('/api/bootstrap').text
    assert client.post('/api/logout',json={},headers=headers).status_code==200
    assert client.get('/api/bootstrap').status_code==401

@pytest.mark.parametrize('body',[[],None,'bad',1])
def test_bad_json(client,body):
    headers=login(client)
    assert client.post('/api/records/Event',json=body,headers=headers).status_code==400

@pytest.mark.parametrize('path',['audit','warehouse/status','warehouse/reports/events'])
def test_staff_cannot_read_management(client,path):
    login(client,'staff')
    assert client.get('/api/'+path).status_code==403

def test_staff_cannot_write(client):
    h=login(client,'staff')
    assert client.post('/api/assignments',json={'volunteer_id':1,'shift_id':2},headers=h).status_code==403
    assert client.post('/api/approvals',json={'volunteer_id':1,'shift_id':1},headers=h).status_code==403

def test_server_paging(client):
    login(client)
    first=client.get('/api/rows/Volunteer?limit=10').json
    second=client.get('/api/rows/Volunteer?limit=10&offset=10').json
    assert first['total']==125 and len(first['rows'])==10
    assert not {r['VolunteerID'] for r in first['rows']} & {r['VolunteerID'] for r in second['rows']}
    assert client.get('/api/rows/Volunteer?limit=101').status_code==400
    assert client.get('/api/rows/Unknown').status_code==403

def test_maintenance_and_dynamic_domain(client):
    h=login(client)
    payload={'key':{},'values':{'IndicatorName':'SHIFT_ROLE','ValueCode':'NEW_TEST','Description':'New role','DisplayOrder':99,'IsActive':1}}
    assert client.post('/api/records/IndicatorValue',json=payload,headers=h).status_code==200
    assert any(r['ValueCode']=='NEW_TEST' for r in client.get('/api/options/SHIFT_ROLE').json['rows'])
    payload['key']={'bad':1}
    assert client.post('/api/records/IndicatorValue',json=payload,headers=h).status_code==400

def test_approval_and_audit_preview(client):
    h=login(client)
    assert client.post('/api/approvals',json={'volunteer_id':1,'shift_id':1},headers=h).status_code==200
    row=client.get('/api/rows/VolunteerHours').json['rows'][0]
    assert row['HoursWorked']==3
    assert client.get('/api/audit?entity=VolunteerShift').status_code==200

def test_mysql_queries_bounded_and_bound_parameters():
    demo=DemoRepository();meta=demo.bootstrap({'username':'demo_manager','password':'demo'})
    class Recording(MySQLRepository):
        def __init__(self):self.calls=[]
        def query(self,c,sql,params=()):
            self.calls.append((sql,params));return [{'Total':0}] if 'COUNT(*)' in sql else []
    repo=Recording();repo.rows({},meta,'Volunteer',{'limit':'10','offset':'20','q':"x' OR 1=1"})
    sql,params=repo.calls[-1]
    assert 'LIMIT %s OFFSET %s' in sql and params[-2:]==(10,20)
    assert "x' OR 1=1" not in sql and any("x' OR 1=1" in str(p) for p in params)
    repo.audit({},meta,{'limit':'10','cursor':'{"ChangedAt":"2026-01-01","EntityName":"Volunteer","VersionId":3,"AttributeName":"VolunteerName"}'})
    sql,params=repo.calls[-1]
    assert 'OFFSET' not in sql and '(ChangedAt,EntityName,VersionId,AttributeName) <' in sql
    assert params[-1]==11

@pytest.mark.parametrize('args',[{'limit':'0'},{'limit':'101'},{'offset':'-1'},{'limit':'x'}])
def test_invalid_pagination(args):
    with pytest.raises(AppError):pagination(args)

def test_protected_field_validation():
    fields=[dict(FieldName='ApprovedBy',IsWritable=False,IsGenerated=False,IsKey=False)]
    with pytest.raises(AppError):validate_values(fields,{'ApprovedBy':1},False)
    with pytest.raises(AppError):validate_key([dict(FieldName='VolunteerID',IsKey=True)],{'bad':1})
