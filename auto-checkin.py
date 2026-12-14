"""Auto check-in for all backends that support it (no Agent needed).
Verified working: Qoder CN, Qoder INTL, WorkBuddy CN.
Nice-to-have (needs live client creds): CodeArts.
Logs results to checkin-log.jsonl. Idempotent: skips if already checked in today.
"""
import json,sys,os,base64,subprocess,urllib.request,urllib.error,ssl,datetime,glob,time,re,shutil
ctx=ssl._create_unverified_context()
# 路径相对脚本自身；换机器不用改。
HERE=os.path.dirname(os.path.abspath(__file__))
PARENT=os.path.dirname(HERE)
ROUTER=os.path.join(PARENT,'Mizuki-Router')
LAB=os.path.join(PARENT,'Mizuki-Lab')
NODE=shutil.which('node') or rNODE
PY=sys.executable
BD=os.path.join(ROUTER,'backends')
LOG=os.path.join(HERE,'checkin-log.jsonl')
def here(name): return os.path.join(HERE,name)

# 时间预算：run-checkin.ps1 传入 Unix 时间戳（UTC 秒），保证整套流程在开机 10 分钟内结束。
# 没传就是不限时（手动跑）。剩得太少时宁可不跑，留给登录补签任务。
try: BUDGET_END=float(os.environ.get('CHECKIN_BUDGET_END','') or 0) or None
except Exception: BUDGET_END=None

def budget_left():
    return None if not BUDGET_END else BUDGET_END-time.time()

def budget_timeout(want,floor=5):
    left=budget_left()
    return want if left is None else max(floor,min(want,left))

def budget_low(need=60):
    left=budget_left()
    return left is not None and left<need

def budget_stop():
    log('budget','pending',f'{int(budget_left())}s left; remaining backends not attempted')

def is_system_session():
    """SYSTEM 身份下拿不到用户 DPAPI 密钥，拉起 GUI 客户端也刷不了 CodeArts 凭据。"""
    return os.environ.get('USERPROFILE','').lower().rstrip('\\').endswith(r'system32\config\systemprofile')

def log(tag,outcome,detail=''):
    rec={'ts':datetime.datetime.now().isoformat(),'tag':tag,'outcome':outcome,'detail':str(detail)[:300]}
    with open(LOG,'a',encoding='utf8') as f:f.write(json.dumps(rec,ensure_ascii=False)+'\n')
    print(f'[{tag}] {outcome} {detail[:200]}',flush=True)

def req(url,method='GET',headers=None,body=None,timeout=20):
    h=headers or {}
    r=urllib.request.Request(url,data=(body.encode() if isinstance(body,str) else body) if body else None,headers=h,method=method)
    try:
        with urllib.request.urlopen(r,timeout=budget_timeout(timeout,3),context=ctx) as resp:
            return resp.status,resp.read().decode('utf8','ignore')
    except urllib.error.HTTPError as e:
        return e.code,e.read().decode('utf8','ignore')
    except Exception as e:
        return 0,str(e)

def qoder_runtime(root):
    """客户端升级会换版本目录，按版本号取最新的 runtime-info.exe。"""
    cands=glob.glob(os.path.join(root,'.qoder-versions','*','resources','umid','runtime-info.exe'))
    if not cands:return ''
    def key(p):
        m=re.search(r'[\\/]\.qoder-versions[\\/]([^\\/]+)[\\/]',p)
        v=m.group(1) if m else '0'
        return tuple(int(x) if x.isdigit() else -1 for x in re.split(r'[.\-_]',v))
    return sorted(cands,key=key)[-1]

def qoder_checkin(tag,openapi,runtime,token):
    if not runtime:return log(tag,'fail','runtime-info.exe not found (client version changed?)')
    def identity():
        out=subprocess.run([runtime],capture_output=True,text=True,timeout=10).stdout.strip().split('\n')[0]
        o=json.loads(out)
        return {'Cosy-MachineToken':o['machineToken'],'Cosy-MachineType':o['machineType']}
    hdr={'Accept':'application/json','Content-Type':'application/json',
         'Authorization':'Bearer '+token,'Cosy-ClientType':'10','User-Agent':'Qoder',**identity()}
    base=openapi+'/sash/api/v1/me/campaigns'
    st,txt=req(base,'GET',hdr)
    if st!=200:return log(tag,'fail',f'campaigns HTTP {st} {txt[:80]}')
    try:j=json.loads(txt)
    except:return log(tag,'fail','bad campaigns json')
    claimable=[c for c in j.get('campaigns',[]) if c.get('actionType')=='CLAIM_BENEFIT' and c.get('claimStatus')=='CLAIMABLE']
    if not claimable:
        claimed=[c for c in j.get('campaigns',[]) if c.get('claimStatus')=='CLAIMED']
        return log(tag,'done',f'no claimable (claimed={len(claimed)})')
    for c in claimable:
        cid=c['campaignId'];amt=c.get('benefit',{}).get('amount')
        st2,t2=req(base+'/'+cid+'/claim','POST',hdr,'{}')
        if st2==200 and '"status":"CLAIMED"' in t2.replace(' ',''):
            log(tag,'claimed',f'+{amt} credits ({cid[:12]})')
        else:
            log(tag,'fail',f'claim HTTP {st2} {t2[:100]}')

def _wb_refresh(path,d):
    rt=d.get('refresh') or ''
    if not rt:return d
    hdr={'X-Refresh-Token':rt,'X-Auth-Refresh-Source':'plugin',
         'X-Domain':d.get('domain') or 'copilot.tencent.com',
         'Content-Type':'application/json','Accept':'application/json',
         'User-Agent':'WorkBuddy/5.9.3'}
    st,txt=req('https://copilot.tencent.com/v2/plugin/auth/token/refresh','POST',hdr,'{}')
    if st!=200:return d
    try:j=json.loads(txt).get('data',{})
    except Exception:return d
    if not j.get('accessToken'):return d
    d['token']=j['accessToken']
    if j.get('refreshToken'):d['refresh']=j['refreshToken']
    if j.get('expiresAt'):d['exp']=int(j['expiresAt'])//1000
    elif j.get('expiresIn'):d['exp']=int(time.time())+int(j['expiresIn'])
    else:
        try:
            pl=json.loads(base64.urlsafe_b64decode(d['token'].split('.')[1]+'='*(-len(d['token'].split('.')[1])%4)))
            d['exp']=int(pl.get('exp') or 0)
        except Exception:pass
    try:json.dump(d,open(path,'w',encoding='utf-8'),ensure_ascii=False,indent=2)
    except Exception:pass
    return d

def workbuddy_checkin():
    bp=os.path.join(BD,'workbuddy-cn-browser.json')
    tok=''
    try:
        d=json.load(open(bp,encoding='utf-8'))
        exp=int(d.get('exp') or 0)
        if exp and exp<=time.time()+300 and d.get('refresh'):
            log('workbuddy-cn','refresh','access token near expiry, refreshing')
            d=_wb_refresh(bp,d)
        tok=d.get('token') or d.get('access') or ''
    except Exception:pass
    if not tok:
        try:
            d=json.load(open(os.path.join(PARENT,'wb-codex-proxy-dist','token.json'),encoding='utf-8'))
            tok=d.get('token') or d.get('access') or d.get('accessToken') or ''
        except Exception:pass
    if not tok:return log('workbuddy-cn','fail','no token (run workbuddy-login.py)')
    try:pl=json.loads(base64.urlsafe_b64decode(tok.split('.')[1]+'='*(-len(tok.split('.')[1])%4)))
    except Exception as e:return log('workbuddy-cn','fail',f'jwt decode {e}')
    uid=pl.get('sub') or pl.get('user_id') or ''
    hdr={'Authorization':'Bearer '+tok,'X-User-Id':uid,'X-Domain':'copilot.tencent.com',
         'X-Product':'SaaS','X-IDE-Type':'WorkBuddy','User-Agent':'WorkBuddy/5.9.3',
         'Content-Type':'application/json','Accept':'application/json'}
    BASE='https://copilot.tencent.com'
    st,txt=req(BASE+'/v2/billing/meter/checkin-activity-status','POST',hdr,'{}')
    if st!=200:return log('workbuddy-cn','fail',f'status HTTP {st}')
    try:d=json.loads(txt).get('data',{})
    except:return log('workbuddy-cn','fail','bad status json')
    if not d.get('active'):return log('workbuddy-cn','inactive','no active campaign')
    if d.get('today_checked_in') or d.get('todayCheckedIn'):
        return log('workbuddy-cn','done',f"streak {d.get('streak_days')}")
    st2,t2=req(BASE+'/v2/billing/meter/daily-checkin','POST',hdr,'{}')
    if st2==200:
        try:got=json.loads(t2).get('data',{})
        except:got={}
        log('workbuddy-cn','claimed',f"+{got.get('credit')} credit, streak {got.get('streak_days')}")
    else:log('workbuddy-cn','fail',f'claim HTTP {st2} {t2[:100]}')

def _qoder_token(bid,region,auth):
    try:
        b=json.load(open(os.path.join(BD,bid+'-browser.json'),encoding='utf-8'))
        t=b.get('token') or b.get('access')
        if t:return t
    except Exception:pass
    return auth.get(region,{}).get('token','')

def main():
    try:auth=json.load(open(os.path.join(BD,'qoder-auth.json'),encoding='utf-8'))
    except Exception:auth={}
    for tag,base,root,region in [
        ('qoder-cn','https://openapi.qoder.com.cn',r'D:\Qoder CN','CN'),
        ('qoder-intl','https://openapi.qoder.sh',r'D:\Qoder','INTL')]:
        if budget_low(): budget_stop(); return
        try:qoder_checkin(tag,base,qoder_runtime(root),_qoder_token(tag,region,auth))
        except Exception as e:log(tag,'fail',f'{type(e).__name__}: {e}'[:150])
    if budget_low(): budget_stop(); return
    try:workbuddy_checkin()
    except Exception as e:log('workbuddy-cn','fail',f'{type(e).__name__}: {e}'[:150])
    # Trae CN: refresh the token headlessly when it is near expiry (refresh tokens rotate,
    # so the script writes the new one back to the client's storage.json), then claim.
    if budget_low(): budget_stop(); return
    try:
        rr=subprocess.run([NODE,here('refresh-trae-auth.cjs')],
                          capture_output=True,text=True,timeout=budget_timeout(90,20))
        rl=[l.strip() for l in (rr.stdout+rr.stderr).split('\n')
            if l.strip() and 'NODE_TLS' not in l and 'Warning:' not in l and 'trace-warnings' not in l]
        status=rl[-1] if rl else 'no output'
        if status.startswith('REFRESHED') or status.startswith('FAIL'):
            log('trae-cn','token',status[:120])
    except Exception as e:
        log('trae-cn','token','refresh skipped: '+str(e)[:80])
    # Re-decode creds from the local client as a fallback (token may have rotated there too).
    try:
        subprocess.run([NODE,here('decode-trae-auth.cjs')],
                       capture_output=True,timeout=budget_timeout(30,10))
        out=subprocess.run([NODE,here('checkin-trae.cjs')],
                           capture_output=True,timeout=budget_timeout(60,15))
        txt=(out.stdout+out.stderr).decode('utf8','ignore')
        lines=[l.strip() for l in txt.split('\n')
               if l.strip() and 'trace-warnings' not in l and 'Warning:' not in l and 'NODE_TLS' not in l]
        last=lines[-1] if lines else ''
        if last.startswith('CLAIMED'): log('trae-cn','claimed',last)
        elif last.startswith('DONE'): log('trae-cn','done',last)
        elif last.startswith('INACTIVE'): log('trae-cn','inactive',last)
        else: log('trae-cn','fail',last[:100])
    except Exception as e:log('trae-cn','fail',str(e)[:100])
    # CodeArts: needs fresh creds + SDK-HMAC-SHA256 signature (handled by checkin-codearts.cjs)
    # Temp creds live ~2h and are renewed from a refresh token in the user's DPAPI store,
    # so a SYSTEM-run check-in can never renew them by itself.
    def _codearts_stale():
        cc=json.loads(subprocess.run([PY,os.path.join(LAB,'codearts-creds-json.py')],
                                     capture_output=True,text=True,timeout=10).stdout)
        exp=cc.get('expiresAt','')
        return not exp or datetime.datetime.fromisoformat(exp.replace('Z','+00:00'))<=datetime.datetime.now(datetime.timezone.utc)

    stale=True
    if budget_low(): budget_stop(); return
    try:
        stale=_codearts_stale()
        if stale and is_system_session():
            log('codearts','pending','creds expired; only an interactive CodeArts session can renew them')
        elif stale:
            log('codearts','refresh','creds expired, starting client to refresh')
            # 必须带窗口启动：无窗口实例不会拉起扩展宿主，续期永远不会发生。
            subprocess.Popen([r'D:\CodeArts Agent\codearts-agent.exe'])
            # 客户端写 state.vscdb 有延迟（WAL 未落盘时读到旧快照）。
            # 先等 30 秒起步，再每 10 秒重读一次凭据，最多轮询到 60 秒。
            for tick in range(6):
                if budget_low(25): break
                time.sleep(10)
                if tick < 2: continue
                stale=_codearts_stale()
                if not stale: break
            if not stale: log('codearts','refresh-ok','client renewed the temp credentials')
            else: log('codearts','refresh-wait','client still has old creds after 60s')
    except Exception as e:
        log('codearts','refresh-skip',str(e)[:80])
    try:
        if stale:
            raise RuntimeError('skip claim: credentials still expired')
        out=subprocess.run([NODE,here('checkin-codearts.cjs')],
                           capture_output=True,timeout=budget_timeout(60,15))
        txt=(out.stdout+out.stderr).decode('utf8','ignore')
        # checkin-codearts.cjs 用同步写输出一行机器可读的 RESULT，避免解析活动列表文案。
        res=[l.strip() for l in txt.split('\n') if l.strip().startswith('RESULT ')]
        status=res[-1][7:].strip() if res else ''
        if status.startswith('CLAIMED'): log('codearts','claimed','daily 50 credits (SDK-signed, '+status+')')
        elif status.startswith('DONE'): log('codearts','done','already claimed today')
        elif status.startswith('INACTIVE'): log('codearts','inactive','no daily campaign')
        elif status.startswith('FAIL'): log('codearts','fail',status[4:].strip()[:120])
        elif 'expired' in txt.lower() or '401' in txt:
            log('codearts','fail','creds expired/401 - start CodeArts client to refresh')
        else:
            log('codearts','check',txt.strip()[:200])
    except Exception as e:
        msg=str(e)
        log('codearts','pending' if msg.startswith('skip claim') else 'fail',msg[:100])
    # AutoClaw: daily sign-in (+200 points), token auto-refresh handled by script.
    if budget_low(): budget_stop(); return
    try:
        out=subprocess.run([NODE,here('checkin-autoclaw.cjs')],
                           capture_output=True,timeout=budget_timeout(90,15))
        txt=(out.stdout+out.stderr).decode('utf8','ignore')
        lines=[l.strip() for l in txt.split('\n') if l.strip() and 'Warning:' not in l and 'trace-warnings' not in l]
        last=lines[-1] if lines else ''
        if last.startswith('CLAIMED'): log('autoclaw','claimed',last)
        elif last.startswith('DONE'): log('autoclaw','done','already claimed today')
        else: log('autoclaw','fail',last[:100])
    except Exception as e:log('autoclaw','fail',str(e)[:100])
    # ZCode: check-in feed live but no claimable gift plan currently; model token needs GUI re-login.
    log('zcode','n/a','check-in feed live, no claimable plan; model token expired (no refresh token, needs GUI re-login)')
    for tag in ['kimi','officeace','qwenwork-cn','qwenwork-intl','trae-global']:
        log(tag,'n/a','no check-in endpoint for this provider')

if __name__=='__main__':main()
