"""Auto check-in for all backends that support it (no Agent needed).
Verified working: Qoder CN, Qoder INTL, WorkBuddy CN.
Nice-to-have (needs live client creds): CodeArts.
Logs results to checkin-log.jsonl. Idempotent: skips if already checked in today.
"""
import json,sys,os,base64,subprocess,urllib.request,urllib.error,ssl,datetime,glob,time
ctx=ssl._create_unverified_context()
BD=r'D:\KaiFa\wb-proxy\Mizuki-Router\backends'
LOG=r'D:\KaiFa\wb-proxy\25-Auto-Token\checkin-log.jsonl'

def log(tag,outcome,detail=''):
    rec={'ts':datetime.datetime.now().isoformat(),'tag':tag,'outcome':outcome,'detail':str(detail)[:300]}
    with open(LOG,'a',encoding='utf8') as f:f.write(json.dumps(rec,ensure_ascii=False)+'\n')
    print(f'[{tag}] {outcome} {detail[:200]}',flush=True)

def req(url,method='GET',headers=None,body=None,timeout=20):
    h=headers or {}
    r=urllib.request.Request(url,data=(body.encode() if isinstance(body,str) else body) if body else None,headers=h,method=method)
    try:
        with urllib.request.urlopen(r,timeout=timeout,context=ctx) as resp:
            return resp.status,resp.read().decode('utf8','ignore')
    except urllib.error.HTTPError as e:
        return e.code,e.read().decode('utf8','ignore')
    except Exception as e:
        return 0,str(e)

def qoder_checkin(tag,openapi,runtime,token):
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
    bp=r'D:\KaiFa\wb-proxy\Mizuki-Router\backends\workbuddy-cn-browser.json'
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
            d=json.load(open(r'D:\KaiFa\wb-proxy\wb-codex-proxy-dist\token.json',encoding='utf-8'))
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
    auth=json.load(open(os.path.join(BD,'qoder-auth.json')))
    qoder_checkin('qoder-cn','https://openapi.qoder.com.cn',
                  r'D:\Qoder CN\.qoder-versions\0.5.20\resources\umid\runtime-info.exe',
                  _qoder_token('qoder-cn','CN',auth))
    qoder_checkin('qoder-intl','https://openapi.qoder.sh',
                  r'D:\Qoder\.qoder-versions\0.5.20\resources\umid\runtime-info.exe',
                  _qoder_token('qoder-intl','INTL',auth))
    workbuddy_checkin()
    # Trae CN: daily check-in. Re-decode creds from the local client first (token may have rotated).
    try:
        subprocess.run(['D:\\nodejs\\node.exe',r'D:\KaiFa\wb-proxy\25-Auto-Token\decode-trae-auth.cjs'],
                       capture_output=True,timeout=30)
        out=subprocess.run(['D:\\nodejs\\node.exe',r'D:\KaiFa\wb-proxy\25-Auto-Token\checkin-trae.cjs'],
                           capture_output=True,timeout=60)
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
    # If creds expired, start the client briefly to refresh them (keeps it Agent-free for the user).
    try:
        cc=json.loads(subprocess.run(['D:\\Python311\\python.exe',r'D:\KaiFa\wb-proxy\Mizuki-Lab\codearts-creds-json.py'],
                                     capture_output=True,text=True,timeout=10).stdout)
        exp=cc.get('expiresAt','')
        stale = not exp or datetime.datetime.fromisoformat(exp.replace('Z','+00:00'))<=datetime.datetime.now(datetime.timezone.utc)
        if stale:
            log('codearts','refresh','creds expired, starting client to refresh')
            subprocess.Popen([r'D:\CodeArts Agent\codearts-agent.exe'],
                             creationflags=0x08000000)  # CREATE_NO_WINDOW
            import time as _t; _t.sleep(20)
    except Exception as e:log('codearts','refresh-skip',str(e)[:80])
    try:
        out=subprocess.run(['D:\\nodejs\\node.exe',r'D:\KaiFa\wb-proxy\25-Auto-Token\checkin-codearts.cjs'],
                           capture_output=True,timeout=60)
        txt=(out.stdout+out.stderr).decode('utf8','ignore')
        # Look specifically at the claim result line, not the campaign list
        claim_lines=[l for l in txt.split('\n') if l.strip().startswith('claim ')]
        if any('"status":"CLAIMED"' in l for l in claim_lines):
            log('codearts','claimed','daily 100 credits (SDK-signed)')
        elif 'claimable: false' in txt or 'claimable: 0' in txt or 'daily campaigns 0' in txt:
            log('codearts','done','already claimed today')
        elif 'expired' in txt.lower() or '401' in txt:
            log('codearts','fail','creds expired/401 - start CodeArts client to refresh')
        else:
            log('codearts','check',txt.strip()[:200])
    except Exception as e:log('codearts','fail',str(e)[:100])
    # AutoClaw: daily sign-in (+200 points), token auto-refresh handled by script.
    try:
        out=subprocess.run(['D:\\nodejs\\node.exe',r'D:\KaiFa\wb-proxy\25-Auto-Token\checkin-autoclaw.cjs'],
                           capture_output=True,timeout=90)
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
