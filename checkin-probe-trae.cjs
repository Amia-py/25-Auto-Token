'use strict';
// Probe Trae CN daily check-in using creds decoded from the local client.
// Tries 15-digit ugDevice (magpie) first, then the client's registered device,
// then trae-mate's clientShape headers. Verifies by reading status back.
const fs=require('fs'),https=require('https'),crypto=require('crypto');
const {createHash}=crypto;
const A=JSON.parse(fs.readFileSync('D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\trae-cn-auth.json','utf8'));
const HOST='api.trae.cn',UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) TRAE-SOLO-CN/0.1.69 Chrome/120.0.6099.291 Electron/28.2.10 Safari/537.36';
const BRAND='ASUS TUF Gaming A15 FA507RM_FA507RM';
function ugDevice(a){
  const id=String(a.deviceId??'');if(/^\d{15}$/.test(id))return id;if(!id&&!a.uid)return id;
  const n=BigInt('0x'+createHash('sha256').update(`trae-cn-device\0${id}\0${a.uid??''}`).digest('hex').slice(0,30));
  return String(100000000000000n+(n%900000000000000n));
}
function ugHeaders(dev){
  return {'Content-Type':'application/json','Authorization':'Cloud-IDE-JWT '+A.token,'User-Agent':UA,
    'x-device-id':dev,'x-device-brand':BRAND,'x-device-type':'Windows','x-os-version':'10.0.22631',
    'x-app-version':'0.1.69','Accept':'application/json'};
}
function req(path,hdr,body){
  return new Promise(res=>{
    const r=https.request({hostname:HOST,path,method:'POST',headers:{...hdr,'Content-Length':Buffer.byteLength(body)}},resp=>{
      let t='';resp.on('data',c=>t+=c);resp.on('end',()=>res({status:resp.statusCode,body:t}));
    });
    r.on('error',e=>res({status:0,body:e.message}));r.write(body);r.end();
  });
}
const B=JSON.stringify({req_source:1});
(async()=>{
  const dev15=ugDevice({deviceId:A.device,uid:A.userId});
  console.log('uid',A.userId,'clientDevice',A.device,'ugDevice15',dev15);
  const plans=[
    ['ugDevice15',ugHeaders(dev15)],
    ['clientDevice',ugHeaders(A.device)],
  ];
  for(const [name,hdr] of plans){
    const st=await req('/trae/api/v2/ug/checkin_credits/status',hdr,B);
    console.log('\n['+name+' status]',st.status,st.body.slice(0,400));
    let s;try{s=JSON.parse(st.body)}catch{continue}
    const d=s.data||s;
    if(st.status===200 && String(s.code)==='0' && d.enable && !d.checked_in){
      const cl=await req('/trae/api/v2/ug/checkin_credits/claim',hdr,B);
      console.log('['+name+' CLAIM]',cl.status,cl.body.slice(0,400));
      const rb=await req('/trae/api/v2/ug/checkin_credits/status',hdr,B);
      console.log('['+name+' readback]',rb.status,rb.body.slice(0,400));
      break;
    }
  }
})().catch(e=>console.error('FATAL',e.stack));
