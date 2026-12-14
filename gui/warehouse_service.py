"""Read-only DuckDB reporting plus explicitly enabled non-destructive load jobs."""
from datetime import datetime,timezone
from pathlib import Path
import os
import shutil
import subprocess
import threading
import uuid
import duckdb
from .db import AppError,clean,pagination
ROOT=Path(__file__).resolve().parents[1]
REPORTS={
 'events':('rpt_hours_by_quarter_event','year_quarter,event_id'),
 'roles':('rpt_hours_by_quarter_role','year_quarter,shift_role_code'),
 'coordinators':('rpt_coordinator_workload','year_quarter,coordinator_id'),
 'volunteers':('rpt_volunteer_summary','volunteer_id')}

class WarehouseService:
    def __init__(self):
        self.report_path=Path(os.environ.get('GUI_REPORTING_DB',str(ROOT/'warehouse/reporting.duckdb')))
        self.wh_path=Path(os.environ.get('GUI_WAREHOUSE_DB',str(ROOT/'warehouse/warehouse.duckdb')))
        self.allow_load=os.environ.get('GUI_ALLOW_WAREHOUSE_LOAD')=='1'
        self.jobs={};self.lock=threading.Lock();self.job_lock=threading.Lock()
    def status(self):
        result=dict(ready=self.report_path.exists(),warehouse_exists=self.wh_path.exists(),load_enabled=self.allow_load,
                    last_refresh=datetime.fromtimestamp(self.report_path.stat().st_mtime,timezone.utc).isoformat() if self.report_path.exists() else None)
        if self.wh_path.exists():
            try:
                with duckdb.connect(str(self.wh_path),read_only=True) as db:
                    cur=db.execute('SELECT * FROM load_watermark ORDER BY source_name');names=[c[0] for c in cur.description]
                    result['watermarks']=clean([dict(zip(names,row)) for row in cur.fetchall()])
            except duckdb.Error:result['watermarks']=[]
        return result
    def read(self,report,args):
        if report not in REPORTS:raise AppError('Unknown warehouse report.')
        if not self.report_path.exists():raise AppError('Reporting database is not built. Run warehouse build, load, and report steps from the setup guide.','not_found',503)
        table,order=REPORTS[report];limit,offset=pagination(args);quarter=args.get('quarter');params=[];where=''
        if quarter and report!='volunteers':where=' WHERE year_quarter=?';params=[quarter]
        with self.lock:
            with duckdb.connect(str(self.report_path),read_only=True) as db:
                total=db.execute('SELECT COUNT(*) FROM '+table+where,params).fetchone()[0]
                cur=db.execute('SELECT * FROM '+table+where+' ORDER BY '+order+' LIMIT ? OFFSET ?',params+[limit,offset]);names=[c[0] for c in cur.description]
                rows=clean([dict(zip(names,row)) for row in cur.fetchall()])
                quarters=[r[0] for r in db.execute('SELECT DISTINCT year_quarter FROM rpt_hours_by_quarter_event ORDER BY year_quarter LIMIT 100').fetchall()]
        return dict(rows=rows,total=total,limit=limit,offset=offset,quarters=quarters,source='DuckDB reporting database')
    def start_load(self):
        if not self.allow_load:raise AppError('Load control is disabled. Set GUI_ALLOW_WAREHOUSE_LOAD=1 and configure BUILD_CNF on the server.','forbidden',403)
        if not self.wh_path.exists():raise AppError('Build the warehouse once from Terminal before running incremental loads.','not_found',409)
        if not shutil.which('duckdb'):raise AppError('The warehouse pipeline needs the DuckDB CLI on the server PATH.','critical',503)
        if not os.environ.get('BUILD_CNF'):raise AppError('Configure the server BUILD_CNF path for the read-only ODS extraction account.','critical',503)
        if self.wh_path!=ROOT/'warehouse/warehouse.duckdb' or self.report_path!=ROOT/'warehouse/reporting.duckdb':
            raise AppError('Load control requires the default repository warehouse paths.','critical',503)
        with self.job_lock:
            if any(j['state']=='running' for j in self.jobs.values()):raise AppError('A warehouse refresh is already running.','conflict',409)
            job_id=uuid.uuid4().hex
            self.jobs[job_id]=dict(id=job_id,state='running',started_at=datetime.now(timezone.utc).isoformat())
        def run():
            try:
                with self.lock:
                    for command in ['load','report']:
                        cp=subprocess.run(['bash',str(ROOT/'warehouse/warehouse.sh'),command],cwd=ROOT,capture_output=True,text=True,timeout=240)
                        if cp.returncode:raise RuntimeError('Warehouse '+command+' failed. Review the warehouse run log on the server.')
                self.jobs[job_id].update(state='succeeded',message='Incremental load and reporting refresh completed.')
            except Exception as exc:self.jobs[job_id].update(state='failed',message=str(exc) if isinstance(exc,RuntimeError) else 'Warehouse refresh failed or timed out. Review server logs.')
            self.jobs[job_id]['finished_at']=datetime.now(timezone.utc).isoformat()
        threading.Thread(target=run,daemon=True).start()
        return self.jobs[job_id]
