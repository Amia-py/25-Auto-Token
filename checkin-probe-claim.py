"""Claim the daily Qoder credits (real action)."""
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
        with urllib.request.urlopen(r,timeout=20,context=ctx) as resp:return resp.status,resp.read().decode('utf8','ignore')
    except urllib.error.HTTPError as e:return e.code,e.read().decode('utf8','ignore')
    except Exception as e:return 0,str(e)
only=sys.argv[1] if len(sys.argv)>1 else None
for tag,s in SITE.items():
    if only and tag!=only:continue
    tok=auth.get(tag,{}).get('token','')
    ident=identity(s['runtime'])
    hdr={'Accept':'application/json','Content-Type':'application/json','Authorization':'Bearer '+tok,'Cosy-ClientType':'10','User-Agent':'Qoder',**ident}
    base=s['openapi']+'/sash/api/v1/me/campaigns'
    st,text=req(base,'GET',hdr)
    try:j=json.loads(text)
    except:print(tag,'list bad',st,text[:100]);continue
    for c in j.get('campaigns',[]):
        if c.get('actionType')=='CLAIM_BENEFIT' and c.get('claimStatus')=='CLAIMABLE':
            cid=c['campaignId'];print(tag,'claiming',cid,'amount',c.get('benefit',{}).get('amount'))
            st2,t2=req(base+'/'+cid+'/claim','POST',hdr,'{}')
            print('  claim =>',st2,t2[:300])
