'use strict';
// AutoClaw daily sign-in. Refreshes token if needed, then POST task-complete.
// Prints: CLAIMED <points> | DONE | FAIL <reason>
const fs=require('fs'),https=require('https'),crypto=require('crypto'),cp=require('child_process');
// 同步写 stdout：管道输出时 console.log 可能在进程退出前丢行。
const say=s=>fs.writeSync(1,String(s)+'\n');
const APP_ID='100003',APP_KEY='38d2391985e2369a5fb8227d8e6cd5e5',PRODUCT='autoclaw';
const HOST='autoglm-acceleration-api.zhipuai.cn';
function md5(s){return crypto.createHash('md5').update(s).digest('hex')}
function jwtExp(t){try{return JSON.parse(Buffer.from(t.split('.')[1],'base64url')).exp}catch{return 0}}
function headers(token){
  const ts=String(Math.floor(Date.now()/1000));
  return {'Content-Type':'application/json','Accept':'*/*','User-Agent':'AutoClaw/2.1.0 (win32-x64)',
    'X-Version':'2.1.0','X-Tm':'win32-x64','X-Product':PRODUCT,'X-Auth-Appid':APP_ID,'X-Auth-TimeStamp':ts,
    'X-Auth-Sign':md5(`${APP_ID}&${ts}&${APP_KEY}`),'X-Trace-Id':crypto.randomBytes(8).toString('hex'),
    'X-Lang':'zh-CN','X-Channel':'AutoClaw26','Origin':'http://localhost:18432','Referer':'http://localhost:18432/',
    'Authorization':'Bearer '+token};
}
function post(path,body,token){
  return new Promise(res=>{
    const s=JSON.stringify(body),h={...headers(token),'Content-Length':Buffer.byteLength(s)};
    const r=https.request({hostname:HOST,path,method:'POST',headers:h},resp=>{
      let t='';resp.on('data',c=>t+=c);resp.on('end',()=>{let j;try{j=JSON.parse(t)}catch{}res({s:resp.statusCode,j,t})});
    });r.on('error',e=>res({s:0,t:e.message}));r.write(s);r.end();
  });
}
(async()=>{
  let token='';
  try{const a=JSON.parse(fs.readFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\autoclaw-access.json','utf8'));
    if(a.access&&jwtExp(a.access)>Date.now()/1000+300)token=a.access;
  }catch{}
  if(!token){
    try{cp.execFileSync(process.execPath,['D:\\KaiFa\\wb-proxy\\Mizuki-Lab\\refresh-autoclaw.cjs'],{timeout:30000,stdio:'ignore'});
      token=JSON.parse(fs.readFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\autoclaw-access.json','utf8')).access;
    }catch(e){return say('FAIL token refresh '+e.message.slice(0,60))}
  }
  let r;
  for(let attempt=0;attempt<3;attempt++){
    r=await post('/autoclaw-proxy/proxy/autoclaw-task-complete',{task_id:'daily_signin',source_id:PRODUCT},token);
    if(r.s>0)break;
    await new Promise(ok=>setTimeout(ok,1500));
  }
  if(r.s===200&&r.j?.data?.success)say('CLAIMED '+(r.j.data.reward_points||0)+' points'+(r.j.data.already_completed?' (already)':''));
  else if(r.j?.data?.already_completed)say('DONE');
  else say('FAIL '+r.s+' '+JSON.stringify(r.j||r.t).slice(0,100));
})().catch(e=>say('FAIL '+e.message));

