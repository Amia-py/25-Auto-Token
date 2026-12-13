"""Probe WorkBuddy CN daily check-in (POST, correct headers)."""
import json,base64,urllib.request,urllib.error,ssl,os
PARENT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ctx=ssl._create_unverified_context()
t={}
tok=''
for _p in (os.path.join(PARENT,'Mizuki-Router','backends','workbuddy-cn-browser.json'),
           os.path.join(PARENT,'wb-codex-proxy-dist','token.json')):
    try:
        t=json.load(open(_p,encoding='utf-8'))
        tok=t.get('token') or t.get('access') or ''
        if tok:break
    except Exception:pass
p=tok.split('.')[1] if '.' in tok else ''
try:pl=json.loads(base64.urlsafe_b64decode(p+'='*(-len(p)%4)))
except:pl={}
uid=pl.get('sub') or pl.get('user_id') or t.get('uid','')
print('uid',uid)
BASE='https://copilot.tencent.com'
hdr={'Authorization':'Bearer '+tok,'X-User-Id':uid,'X-Domain':'copilot.tencent.com',
     'X-Product':'SaaS','X-IDE-Type':'WorkBuddy','User-Agent':'WorkBuddy/5.9.3',
     'Content-Type':'application/json','Accept':'application/json'}
def req(path,body=None):
    r=urllib.request.Request(BASE+path,data=json.dumps(body or {}).encode(),headers=hdr,method='POST')
    try:
        with urllib.request.urlopen(r,timeout=20,context=ctx) as resp:return resp.status,resp.read().decode('utf8','ignore')
    except urllib.error.HTTPError as e:return e.code,e.read().decode('utf8','ignore')
    except Exception as e:return 0,str(e)
st,txt=req('/v2/billing/meter/checkin-activity-status')
print('status',st,txt[:600])
if st==200:
    try:
        j=json.loads(txt);d=j.get('data',j)
        active=d.get('active');checked=d.get('today_checked_in') or d.get('todayCheckedIn')
        print('active',active,'checked',checked)
        if active and not checked:
            st2,t2=req('/v2/billing/meter/daily-checkin')
            print('CLAIM',st2,t2[:400])
    except Exception as e:print('parse',e)
