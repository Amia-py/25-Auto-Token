'use strict';
// Probe ZCode marketing feed + claim. Uses decoded zcode-auth.json (session jwt).
const fs=require('fs'),https=require('https'),crypto=require('crypto');
const A=JSON.parse(fs.readFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\zcode-auth.json','utf8'));
const JWT=A.jwt;
const DEVICE='063a8e0c-32a1-46b6-bbfc-c6b923b6e6f4'; // stable device from uid
const APP='4.0.0';
const H={'Content-Type':'application/json','Accept':'application/json','User-Agent':'ZCode/'+APP,
  'Authorization':'Bearer '+JWT,'X-Device-Mid':DEVICE,'X-ZCode-App-Version':APP,'X-Platform':'win32','X-Client-Language':'zh-CN'};
function req(path,method='GET',body){
  return new Promise(res=>{
    const s=body?JSON.stringify(body):null;
    const h={...H};if(s)h['Content-Length']=Buffer.byteLength(s);
    const r=https.request({hostname:'zcode.z.ai',path,method,headers:h},resp=>{
      let t='';resp.on('data',c=>t+=c);resp.on('end',()=>res({s:resp.statusCode,t}));
    });
    r.on('error',e=>res({s:0,t:e.message}));if(s)r.write(s);r.end();
  });
}
(async()=>{
  // client/configs first: tells whether captcha is on
  const cfg=await req('/api/v1/client/configs');
  console.log('configs HTTP',cfg.s,cfg.t.slice(0,400));
  let captcha=null;
  try{const j=JSON.parse(cfg.t);captcha=j.configs?.captcha;console.log('captcha config',JSON.stringify(captcha))}catch{}
  // touch feed
  const tf=await req('/api/v1/marketing/touch?seq=0');
  console.log('\ntouch HTTP',tf.s,'len',tf.t.length);
  console.log(tf.t.slice(0,1200));
  fs.writeFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\tests\\zp\\zcode-touch.json',tf.t);
  // extract claim plans from deliveries
  let plans=[];
  try{
    const j=JSON.parse(tf.t);
    const walk=(o)=>{
      if(!o||typeof o!=='object')return;
      if(o.type==='claim_zcode_plan'&&o.args?.plan_id)plans.push({id:o.args.plan_id,name:o.args.name||''});
      for(const v of Object.values(o))if(typeof v==='object')walk(v);
    };
    walk(j);
  }catch{}
  console.log('\nclaim plans',plans.length,plans.slice(0,10));
  if(plans.length){
    const c=await req('/api/v1/zcode-plan/billing/claim','POST',{plan_id:plans[0].id});
    console.log('CLAIM',plans[0].id,'=>',c.s,c.t.slice(0,400));
  }
})().catch(e=>console.log('FATAL',e.message));
