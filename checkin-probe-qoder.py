"""Probe Qoder campaigns check-in using device token + native device identity."""
import json,sys,subprocess,urllib.request,urllib.error,ssl,os
BD=os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","Mizuki-Router","backends")
ctx=ssl._create_unverified_context()
SITE={
 'CN':{'openapi':'https://openapi.qoder.com.cn','runtime':r'D:\Qoder CN\.qoder-versions\0.5.20\resources\umid\runtime-info.exe'},
 'INTL':{'openapi':'https://openapi.qoder.sh','runtime':r'D:\Qoder\.qoder-versions\0.5.20\resources\umid\runtime-info.exe'},
}
auth=json.load(open(os.path.join(BD,'qoder-auth.json')))
def identity(exe):
    out=subprocess.run([exe],capture_output=True,text=True,timeout=10).stdout.strip().split('\n')[0]
    o=json.loads(out)
    return {'Cosy-MachineToken':o['machineToken'],'Cosy-MachineType':o['machineType']}
def req(url,method,h,body=None):
    r=urllib.request.Request(url,data=(body.encode() if body else None),headers=h,method=method)
    try:
        with urllib.request.urlopen(r,timeout=20,context=ctx) as resp:
            return resp.status,resp.read().decode('utf8','ignore')
    except urllib.error.HTTPError as e:return e.code,e.read().decode('utf8','ignore')
    except Exception as e:return 0,str(e)
for tag,s in SITE.items():
    tok=auth.get(tag,{}).get('token','')
    rid=auth.get(tag,{}).get('refreshToken','')
    print('\n===',tag,'token',tok[:14],'refresh',rid[:14] if rid else '-')
    ident=identity(s['runtime']);print('identity',{k:v[:20] for k,v in ident.items()})
    hdr={'Accept':'application/json','Content-Type':'application/json','Authorization':'Bearer '+tok,'Cosy-ClientType':'10','User-Agent':'Qoder',**ident}
    url=s['openapi']+'/sash/api/v1/me/campaigns'
    status,text=req(url,'GET',hdr)
    print('campaigns',status,text[:600])
