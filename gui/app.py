"""Run: python -m gui.app [--demo] [--port 5000]. Defaults to loopback only."""
from collections import defaultdict
from datetime import date
from functools import wraps
import argparse
import hmac
import os
import secrets
import threading
import time
import pymysql
import duckdb
from flask import Flask,g,jsonify,render_template,request,session
from .db import AppError,MySQLRepository,clean
from .warehouse_service import WarehouseService

class SessionStore:
    def __init__(self,ttl=3600):self.items={};self.lock=threading.RLock();self.ttl=ttl
    def put(self,credentials):
        with self.lock:
            now=time.time();self.items={k:v for k,v in self.items.items() if v['expires']>now}
            if len(self.items)>=100:raise AppError('Too many active sessions. Try again later.','retry',503)
            sid=secrets.token_urlsafe(32);self.items[sid]=dict(credentials=credentials,expires=now+self.ttl);return sid
    def get(self,sid):
        with self.lock:
            item=self.items.get(sid)
            if not item or item['expires']<=time.time():self.items.pop(sid,None);return None
            item['expires']=time.time()+self.ttl;return item['credentials']
    def remove(self,sid):
        with self.lock:self.items.pop(sid,None)

def create_app(repository=None,warehouse=None):
    app=Flask(__name__)
    app.config.update(SECRET_KEY=os.environ.get('GUI_SECRET_KEY') or secrets.token_hex(32),
        MAX_CONTENT_LENGTH=32*1024,SESSION_COOKIE_HTTPONLY=True,SESSION_COOKIE_SAMESITE='Strict',
        SESSION_COOKIE_SECURE=os.environ.get('GUI_COOKIE_SECURE')=='1')
    repo=repository or MySQLRepository();wh=warehouse or WarehouseService();store=SessionStore()
    attempts=defaultdict(list)
    app.extensions.update(gui_repository=repo,gui_sessions=store,gui_warehouse=wh)
    def protected(fn):
        @wraps(fn)
        def wrapped(*args,**kwargs):
            credentials=store.get(session.get('sid'))
            if not credentials:raise AppError('Please sign in again.','unauthenticated',401)
            g.credentials=credentials;g.meta=repo.bootstrap(credentials)
            return fn(*args,**kwargs)
        return wrapped
    def manager():
        # Reporting is a management interface; no privilege is taken from a client field.
        if g.meta['person']['StaffRole']!='Manager':raise AppError('This page is restricted to Managers.','forbidden',403)
    def payload():
        data=request.get_json(silent=True)
        if not isinstance(data,dict):raise AppError("Request body must be a JSON object.")
        return data
    @app.before_request
    def csrf():
        if request.method in ['POST','PUT','PATCH','DELETE']:
            expected=session.get('csrf','');received=request.headers.get('X-CSRF-Token','')
            if not expected or not hmac.compare_digest(expected,received):raise AppError('Refresh the page and try again.','forbidden',403)
            origin=request.headers.get('Origin')
            if origin and origin.rstrip('/')!=request.host_url.rstrip('/'):raise AppError('Cross-origin writes are blocked.','forbidden',403)
    @app.after_request
    def headers(response):
        response.headers['Cache-Control']='no-store'
        response.headers['X-Content-Type-Options']='nosniff'
        response.headers['Referrer-Policy']='same-origin'
        response.headers['Content-Security-Policy']="default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"
        return response
    @app.errorhandler(AppError)
    def app_error(exc):return jsonify(error=dict(kind=exc.kind,message=exc.message,retryable=exc.kind=='retry')),exc.status
    @app.errorhandler(pymysql.MySQLError)
    def mysql_error(exc):
        number=exc.args[0] if exc.args else 0;message=str(exc.args[1]) if len(exc.args)>1 else 'Database request failed.'
        kind=message.split(':',1)[0].lower()
        if number in [1205,1213]:kind='retry'
        if number in [1044,1045,1142,1370]:kind='forbidden';message='Database access was denied. Check your login and role permissions.'
        if number==1305:kind='critical';message='GUI procedures are not installed. Follow gui/README.md.'
        if kind not in ['invalid','conflict','not_found','forbidden','critical','retry']:
            app.logger.error('MySQL operation failed (error %s)',number);kind='critical';message='The database request failed. Check the server configuration and logs.'
        status={'invalid':400,'conflict':409,'not_found':404,'forbidden':403,'critical':503,'retry':409}[kind]
        return jsonify(error=dict(kind=kind,message=message,retryable=kind=='retry',mysql_errno=number)),status
    @app.errorhandler(duckdb.Error)
    def reporting_error(exc):
        app.logger.error("Reporting query failed (%s)",type(exc).__name__)
        return jsonify(error=dict(kind="critical",message="Reporting database is unavailable or incompatible. Refresh it using the setup guide.")),503
    @app.errorhandler(413)
    def too_large(exc):return jsonify(error=dict(kind='invalid',message='Request is too large.')),413
    @app.get('/')
    def index():return render_template('index.html',demo=repo.demo)
    @app.get('/api/session')
    def state():
        session.setdefault('csrf',secrets.token_urlsafe(32))
        return jsonify(csrf=session['csrf'],signed_in=store.get(session.get('sid')) is not None,demo=repo.demo)
    @app.post('/api/login')
    def login():
        address=request.remote_addr;now=time.time();attempts[address]=[t for t in attempts[address] if now-t<60]
        if len(attempts[address])>=10:raise AppError('Too many sign-in attempts. Wait a minute.','retry',429)
        data=payload();username=data.get('username');password=data.get('password','')
        if not isinstance(username,str) or not username.strip() or not isinstance(password,str):raise AppError('Enter your database username and password.')
        attempts[address].append(now);credentials=dict(username=username.strip(),password=password)
        meta=repo.bootstrap(credentials)
        store.remove(session.get('sid'));session.clear();session['sid']=store.put(credentials);session['csrf']=secrets.token_urlsafe(32)
        attempts[address]=[]
        return jsonify(csrf=session['csrf'],metadata=clean(meta))
    @app.post('/api/logout')
    def logout():
        store.remove(session.get('sid'));session.clear();session['csrf']=secrets.token_urlsafe(32);return jsonify(csrf=session['csrf'])
    @app.get('/api/bootstrap')
    @protected
    def bootstrap():return jsonify(clean(g.meta))
    @app.get('/api/dashboard')
    @protected
    def dashboard():return jsonify(repo.dashboard(g.credentials,g.meta,request.args.get('date',date.today().isoformat())))
    @app.get('/api/rows/<entity>')
    @protected
    def rows(entity):return jsonify(repo.rows(g.credentials,g.meta,entity,request.args))
    @app.get('/api/options/<domain>')
    @protected
    def options(domain):return jsonify(rows=repo.options(g.credentials,g.meta,domain,str(request.args.get('q',''))[:100]))
    @app.post('/api/records/<entity>')
    @protected
    def save(entity):
        data=payload();key=data.get('key',{});values=data.get('values',{})
        if not isinstance(key,dict):raise AppError('Record key must be an object.')
        return jsonify(repo.save(g.credentials,g.meta,entity,key,values))
    @app.post('/api/assignments')
    @protected
    def assignment():return jsonify(repo.assignment(g.credentials,g.meta,payload()))
    @app.post('/api/approvals')
    @protected
    def approve():return jsonify(repo.approve(g.credentials,g.meta,payload()))
    @app.get('/api/audit')
    @protected
    def audit():return jsonify(repo.audit(g.credentials,g.meta,request.args))
    @app.get('/api/reports/<int:number>')
    @protected
    def report(number):return jsonify(repo.report(g.credentials,g.meta,number,request.args))
    @app.get('/api/warehouse/status')
    @protected
    def warehouse_status():manager();return jsonify(wh.status())
    @app.get('/api/warehouse/reports/<name>')
    @protected
    def warehouse_report(name):manager();return jsonify(wh.read(name,request.args))
    @app.post('/api/warehouse/load')
    @protected
    def warehouse_load():manager();return jsonify(wh.start_load()),202
    @app.get('/api/warehouse/jobs/<job>')
    @protected
    def warehouse_job(job):
        manager()
        if job not in wh.jobs:raise AppError('Load job not found.','not_found',404)
        return jsonify(wh.jobs[job])
    return app

def main():
    p=argparse.ArgumentParser();p.add_argument('--demo',action='store_true');p.add_argument('--port',type=int,default=5000);p.add_argument('--host',default='127.0.0.1');a=p.parse_args()
    repo=None
    if a.demo:
        from .demo import DemoRepository
        repo=DemoRepository()
    app=create_app(repo)
    app.run(host=a.host,port=a.port,debug=False,threaded=True)
if __name__=='__main__':main()
