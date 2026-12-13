'use strict';
// CodeArts daily check-in: GET /v1/ops/delivery?channel=IDE -> find USER_LOGIN
// campaign titled 签到/每日 -> POST /v1/ops/claim {campaignId, channel:'IDE'}.
// Signed with SDK-HMAC-SHA256; Agent-Type/X-Language are NOT signed.
const https=require('node:https'),crypto=require('node:crypto'),fs=require('node:fs');
const path=require('node:path');
const a=require(path.join(__dirname,'..','Mizuki-Router','backends','codearts-adapter.js'));
// stdout 到管道时 console.log 是异步的，进程退出可能丢掉最后一行（签到结果就没了）。
// 统一用同步写，Python 侧才能稳定拿到 RESULT。
const say=s=>fs.writeSync(1,String(s)+'\n');
function hexsha(x){return crypto.createHash('sha256').update(x).digest('hex')}
function hmacsha(k,d){return crypto.createHmac('sha256',k).update(d).digest('hex')}
function uriEncode(s){return encodeURIComponent(s).replace(/[!'()*]/g,c=>'%'+c.charCodeAt(0).toString(16).toUpperCase())}
function canonicalUri(uri){let s=uri.split('/').map(uriEncode).join('/');return s.endsWith('/')?s:s+'/'}
function sign(method,host,path,query,creds,bodyBuf){
  const h={'Host':host,'Content-Type':'application/json','X-Security-Token':creds.securityToken,
    'X-Sdk-Date':new Date().toISOString().replace(/[-:]/g,'').replace(/\.\d{3}Z$/,'Z'),
    'Agent-Type':'PromptCenter','X-Language':'zh-cn'};
  const ph=hexsha(bodyBuf&&bodyBuf.length?bodyBuf:Buffer.alloc(0));
  // signed headers exclude Agent-Type/X-Language
  const signedKeys=['host','x-sdk-date','x-security-token','content-type'].filter(k=>k!=='agent-type'&&k!=='x-language');
  const all={};for(const k of Object.keys(h))all[k.toLowerCase()]=String(h[k]);
  const signed=signedKeys.filter(k=>all[k]!==undefined).sort();
  const canonHeaders=signed.map(k=>k+':'+all[k]+'\n').join('');
  const qp=Object.keys(query||{}).sort();
  const canonQuery=qp.map(k=>uriEncode(k)+'='+uriEncode(String(query[k]))).join('&');
  const canonical=[method,canonicalUri(path),canonQuery,canonHeaders,signed.join(';'),ph].join('\n');
  const sts='SDK-HMAC-SHA256\n'+h['X-Sdk-Date']+'\n'+hexsha(Buffer.from(canonical));
  h['Authorization']='SDK-HMAC-SHA256 Access='+creds.accessKey+', SignedHeaders='+signed.join(';')+', Signature='+hmacsha(creds.secretKey,sts);
  return h;
}
function req(host,path,query,method,headers,body){
  const q=Object.keys(query||{}).map(k=>uriEncode(k)+'='+uriEncode(String(query[k]))).join('&');
  return new Promise(res=>{
    const r=https.request({hostname:host,port:443,path:path+(q?'?'+q:''),method,headers},resp=>{
      let t='';resp.on('data',c=>t+=c);resp.on('end',()=>res({status:resp.statusCode,body:t}));
    });
    r.on('error',e=>res({status:0,body:e.message}));
    if(body)r.write(body);r.end();
  });
}
(async()=>{
  const creds=a.loadCreds();
  say('creds '+(creds&&creds.accessKey)+' exp '+(creds&&creds.expiresAt));
  if(!creds){say('RESULT FAIL no credentials');return;}
  const HOST='snap-access.cn-north-4.myhuaweicloud.com';
  // 1 delivery list
  const h1=sign('GET',HOST,'/v1/ops/delivery',{channel:'IDE'},creds,null);
  const r1=await req(HOST,'/v1/ops/delivery',{channel:'IDE'},'GET',h1,null);
  say('delivery '+r1.status+' '+r1.body.slice(0,300));
  if(r1.status!==200){say('RESULT FAIL delivery HTTP '+r1.status+' '+r1.body.slice(0,120));return;}
  let items=[];try{items=JSON.parse(r1.body).data?.items||[]}catch(e){say('RESULT FAIL bad delivery json');return;}
  const daily=items.filter(it=>it.type==='USER_LOGIN' && /签到|每日/.test(it.title||''));
  say('daily campaigns '+daily.length+' '+JSON.stringify(daily.map(x=>({id:x.campaignId,title:x.title,claimable:x.claimable,status:x.status}))));
  if(!daily.length){say('RESULT INACTIVE no daily campaign');return;}
  // 2 claim
  let claimed=0;
  for(const c of daily){
    if(!c.claimable)continue;
    const body=Buffer.from(JSON.stringify({campaignId:c.campaignId,channel:'IDE'}));
    const h2=sign('POST',HOST,'/v1/ops/claim',{},creds,body);
    const r2=await req(HOST,'/v1/ops/claim',{},'POST',h2,body);
    say('claim '+c.campaignId+' => '+r2.status+' '+r2.body.slice(0,300));
    if(r2.status===200 && /"status"\s*:\s*"CLAIMED"/.test(r2.body))claimed++;
  }
  if(claimed)say('RESULT CLAIMED '+claimed+' campaign(s)');
  else say('RESULT DONE already claimed today');
})().catch(e=>{say('FATAL '+e.stack);say('RESULT FAIL '+e.message);});
