"""Read-only HTTP/service/MySQL smoke check; does not build or modify business data."""
import argparse
import getpass
from .app import create_app

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--username',required=True)
    args=parser.parse_args()
    client=create_app().test_client()
    csrf=client.get('/api/session').json['csrf']
    response=client.post('/api/login',json=dict(username=args.username,password=getpass.getpass('MySQL password: ')),headers={'X-CSRF-Token':csrf})
    if response.status_code!=200:raise SystemExit('FAIL login: '+str(response.json))
    meta=response.json['metadata'];paths=['/api/dashboard']
    paths += ['/api/rows/'+e['EntityName']+'?limit=2' for e in meta['entities']]
    hours=any(e['AssetName']=='VolunteerHours' and e['Permission']=='SELECT' for e in meta['entitlements'])
    paths += ['/api/reports/'+str(n)+'?limit=2' for n in range(1,10) if hours or n not in [4,5,6]]
    if meta['person']['StaffRole']=='Manager':paths += ['/api/audit?limit=2','/api/audit?rejected=1&limit=2','/api/warehouse/status']
    failures=0
    for path in paths:
        result=client.get(path)
        ok=result.status_code==200
        print(('PASS ' if ok else 'FAIL ')+path)
        if not ok:failures+=1;print(result.json)
    raise SystemExit(1 if failures else 0)
if __name__=='__main__':main()
