'use strict';
// Trae CN daily check-in (no Agent needed). Reads creds decoded from the local
// client, uses magpie's 15-digit ugDevice id, verifies by reading status back.
// Prints one line: "CLAIMED +100" | "DONE" | "INACTIVE" | "FAIL <reason>".
const fs=require('fs'),https=require('https'),crypto=require('crypto');
// stdout 到管道时 console.log 是异步的，进程退出可能丢掉最后一行；用同步写保证调用方能拿到结果。
const say=s=>fs.writeSync(1,String(s)+'\n');
const A=JSON.parse(fs.readFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\trae-cn-auth.json','utf8'));
const UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) TRAE-SOLO-CN/0.1.69 Chrome/120.0.6099.291 Electron/28.2.10 Safari/537.36';
function ugDevice(a){
  const id=String(a.deviceId??'');
  if(/^\d{15}$/.test(id))return id;
  if(!id&&!a.uid)return id;
  const n=BigInt('0x'+crypto.createHash('sha256').update(`trae-cn-device\0${id}\0${a.uid??''}`).digest('hex').slice(0,30));
  return String(100000000000000n+(n%900000000000000n));
}
const HDR={'Content-Type':'application/json','Authorization':'Cloud-IDE-JWT '+A.token,'User-Agent':UA,
  'x-device-id':ugDevice({deviceId:A.device,uid:A.userId}),
  'x-device-brand':'ASUS TUF Gaming A15 FA507RM_FA507RM','x-device-type':'Windows',
  'x-os-version':'10.0.22631','x-app-version':'0.1.69','Accept':'application/json'};
const BODY=JSON.stringify({req_source:1});
function req(path){
  return new Promise(res=>{
    const r=https.request({hostname:'api.trae.cn',path,method:'POST',headers:{...HDR,'Content-Length':Buffer.byteLength(BODY)}},resp=>{
      let t='';resp.on('data',c=>t+=c);resp.on('end',()=>{let j;try{j=JSON.parse(t)}catch{}res({s:resp.statusCode,j})});
    });
    r.on('error',e=>res({s:0,j:{message:e.message}}));r.write(BODY);r.end();
  });
}
(async()=>{
  const st=await req('/trae/api/v2/ug/checkin_credits/status');
  const d=st.j?.data||st.j||{};
  if(st.s===401||String(st.j?.code)==='1001')return say('FAIL token expired (401/1001)');
  if(st.s!==200||String(st.j?.code)!=='0')return say('FAIL status HTTP '+st.s+' '+JSON.stringify(st.j));
  if(!d.enable)return say('INACTIVE');
  if(d.checked_in)return say('DONE streak-credits='+d.credits);
  const cl=await req('/trae/api/v2/ug/checkin_credits/claim');
  if(String(cl.j?.code)!=='0')return say('FAIL claim '+JSON.stringify(cl.j));
  // Trae answers code 0 even when nothing registered: read status back.
  const rb=await req('/trae/api/v2/ug/checkin_credits/status');
  const rd=rb.j?.data||rb.j||{};
  if(rd.checked_in)say('CLAIMED +'+(cl.j.credits||cl.j.extra_credits||rd.credits||100));
  else say('FAIL claim code 0 but readback not checked in');
})().catch(e=>say('FAIL '+e.message));

