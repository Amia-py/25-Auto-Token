'use strict';
// Headless refresh for Trae CN (no GUI needed).
//
// The client stores the auth blob in storage.json with a fixed codec, and the
// device EC key pair next to it. Both are readable without the user session,
// so a SYSTEM scheduled task can renew the token by itself.
//
// POST https://api.trae.cn/trae/api/v3/oauth/ExchangeToken
//   body  {ClientID, ClientSecret:"", RefreshToken, DeviceInfo, DeviceProof, IDEVersion}
//   proof  ECDSA-SHA256 over "POST\n/path\nClientID\nRefreshToken\ntimestamp\nnonce"
//
// Writes the rotated token back to storage.json (refresh tokens rotate on every
// exchange) and to Mizuki-Router/backends/trae-cn-auth.json for the check-in.
//
// Usage: node refresh-trae-auth.cjs [--force] [--dry]
// Prints one line: FRESH | REFRESHED <exp> | FAIL <reason>
const fs=require('fs'),os=require('os'),path=require('path'),crypto=require('crypto'),https=require('https');
// 同步写 stdout：被调用方按最后一行判断续期结果，不能丢。
const say=s=>fs.writeSync(1,String(s)+'\n');
const {createDecipheriv,createCipheriv,createHash,randomBytes}=crypto;

const STORAGE='C:\\Users\\1\\AppData\\Roaming\\Trae CN\\User\\globalStorage\\storage.json';
const AUTH_OUT='D:\\KaiFa\\wb-proxy\\Mizuki-Router\\backends\\trae-cn-auth.json';
const HOST='api.trae.cn';
const EXCHANGE_PATH='/trae/api/v3/oauth/ExchangeToken';
const CLIENT_ID='ono9krqynydwx5';         // product.json iCubeApp.authConfig.TRAE.stable
const APP_VERSION='3.4.28';               // product.json appVersion
const AUTH_KEY='iCubeAuthInfo://icube.cloudide';
const DEVICE_PREFIX='iCubeAuthInfo://icube-dc:';
const FORCE=process.argv.includes('--force');
const DRY=process.argv.includes('--dry');

// ---- client codec -----------------------------------------------------------
const xorOf=(a,b)=>Buffer.from(a.map((x,i)=>x^b[i]));
const CODEC={
  '746305100000': xorOf(
    [82,9,106,213,48,54,165,56,191,64,163,158,129,243,215,251,124,227,57,130,155,47,255,135,52,142,67,68,196,222,233,203,84,123,148,50,166,194,35,61,238,76,149,11,66,250,195,78,8,46,161,102,40,217,36,178,118,91,162,73,109,139,209,37],
    [31,221,168,51,136,7,199,49,177,18,16,89,39,128,236,95,96,81,127,169,25,181,74,13,45,229,122,159,147,201,156,239,160,224,59,77,174,42,245,176,200,235,187,60,131,83,153,97,23,43,4,126,186,119,214,38,225,105,20,99,85,33,12,125]),
};
const PREFIX=Buffer.from([0x74,0x63,0x05,0x10,0x00,0x00]);

function clientDecode(b64){
  const buf=Buffer.from(b64,'base64');
  const salt=CODEC[buf.subarray(0,6).toString('hex')];
  if(!salt||buf.length<=102)throw new Error('not the client codec');
  const key=createHash('sha512').update(Buffer.concat([createHash('sha512').update(buf.subarray(6,38)).digest(),salt])).digest();
  const d=createDecipheriv('aes-128-cbc',key.subarray(0,16),key.subarray(16,32));
  const out=Buffer.concat([d.update(buf.subarray(38)),d.final()]);
  const body=out.subarray(64);
  if(out.length<64||!createHash('sha512').update(body).digest().equals(out.subarray(0,64)))throw new Error('checksum mismatch');
  return body.toString('utf8');
}
function clientEncode(text){
  const salt=CODEC[PREFIX.toString('hex')];
  const r=randomBytes(32);
  const key=createHash('sha512').update(Buffer.concat([createHash('sha512').update(r).digest(),salt])).digest();
  const body=Buffer.from(text,'utf8');
  const plain=Buffer.concat([createHash('sha512').update(body).digest(),body]);
  const c=createCipheriv('aes-128-cbc',key.subarray(0,16),key.subarray(16,32));
  return Buffer.concat([PREFIX,r,c.update(plain),c.final()]).toString('base64');
}

// ---- helpers ----------------------------------------------------------------
function fail(msg){say('FAIL '+msg);process.exit(0);}
function isoFromMs(ms){return ms?new Date(ms).toISOString():null;}
function stale(auth,minutes){
  const exp=Date.parse(auth.expiredAt||'')||0;
  return Date.now()+minutes*60000>=exp;
}
function postJson(host,urlPath,body,headers){
  return new Promise(resolve=>{
    const payload=Buffer.from(JSON.stringify(body));
    const req=https.request({hostname:host,port:443,path:urlPath,method:'POST',timeout:60000,
      headers:Object.assign({'Content-Type':'application/json','Content-Length':payload.length},headers||{})},
      res=>{let t='';res.on('data',c=>t+=c);res.on('end',()=>resolve({status:res.statusCode,body:t}));});
    req.on('error',e=>resolve({status:0,body:e.message}));
    req.on('timeout',()=>req.destroy(new Error('timeout')));
    req.write(payload);req.end();
  });
}
function deviceInfo(publicKeyPEM,deviceId){
  const cpu=os.cpus()[0]||{};
  return {
    DeviceID:deviceId,MachineID:telemetryMachineId(),
    PlatformCode:'IDE_PC',DeviceType:'PC',DeviceName:os.hostname(),
    DeviceModel:'',ClientVersion:APP_VERSION,DevicePublicKey:publicKeyPEM,
    DeviceBrand:'',DeviceCPU:cpu.model||'',OSInfo:os.type()||'',
    OSVersion:os.release()||'',
  };
}
let _machineId=null;
function telemetryMachineId(){
  if(_machineId!==null)return _machineId;
  try{_machineId=JSON.parse(fs.readFileSync(STORAGE,'utf8'))['telemetry.machineId']||'';}
  catch{_machineId='';}
  return _machineId;
}

(async()=>{
  let doc;
  try{doc=JSON.parse(fs.readFileSync(STORAGE,'utf8'));}
  catch(e){return fail('cannot read storage.json: '+e.message);}

  let auth;
  try{auth=JSON.parse(clientDecode(doc[AUTH_KEY]));}
  catch(e){return fail('cannot decode auth blob: '+e.message);}
  if(!auth.refreshToken)return fail('no refreshToken in auth blob');

  // Refresh tokens rotate on every exchange, so never rotate behind a running
  // client: it would keep the old one in memory and write it back on exit,
  // leaving a dead refresh token on disk. A live client refreshes itself.
  const clientRunning=(()=>{try{
    const out=require('child_process').execFileSync('tasklist',
      ['/FI','IMAGENAME eq Trae CN.exe','/NH'],{encoding:'latin1',windowsHide:true});
    return out.toLowerCase().includes('trae cn.exe');
  }catch{return false;}})();
  if(clientRunning&&!FORCE){
    if((Date.parse(auth.expiredAt||'')||0)>Date.now()){
      writeAuthOut(doc,auth);
      return say('FRESH '+auth.expiredAt+' (client running)');
    }
    return fail('client is running with an expired token; let it refresh itself');
  }

  if(!FORCE && !stale(auth,1440)){
    writeAuthOut(doc,auth);
    return say('FRESH '+auth.expiredAt);
  }

  const devKey=Object.keys(doc).find(k=>k.startsWith(DEVICE_PREFIX));
  if(!devKey)return fail('device key not found');
  let keys;
  try{keys=JSON.parse(clientDecode(doc[devKey]));}
  catch(e){return fail('cannot decode device key: '+e.message);}
  if(!keys.privateKeyPEM||!keys.publicKeyPEM)return fail('device key incomplete');

  const ts=Math.floor(Date.now()/1000);
  const nonce=randomBytes(16).toString('hex');
  const msg=['POST',EXCHANGE_PATH,CLIENT_ID,auth.refreshToken,String(ts),nonce].join('\n');
  const signature=crypto.sign('sha256',Buffer.from(msg),keys.privateKeyPEM).toString('base64');

  const body={
    ClientID:CLIENT_ID,ClientSecret:'',RefreshToken:auth.refreshToken,
    DeviceInfo:deviceInfo(keys.publicKeyPEM,devKey.slice(DEVICE_PREFIX.length)),
    DeviceProof:{Signature:signature,Timestamp:ts,Nonce:nonce},
    IDEVersion:APP_VERSION,
  };

  const res=await postJson(HOST,EXCHANGE_PATH,body,{'x-cloudide-token':auth.token||''});
  if(res.status!==200)return fail('exchange HTTP '+res.status+' '+(res.body||'').slice(0,200));
  let result;
  try{result=JSON.parse(res.body).Result||{};}
  catch(e){return fail('exchange bad json: '+res.body.slice(0,160));}
  if(!result.Token)return fail('exchange returned no Token: '+res.body.slice(0,200));

  const next=Object.assign({},auth,{
    token:result.Token,
    refreshToken:result.RefreshToken||auth.refreshToken,
    expiredAt:isoFromMs(result.TokenExpireAt)||auth.expiredAt,
    refreshExpiredAt:isoFromMs(result.RefreshExpireAt)||auth.refreshExpiredAt,
    tokenReleaseAt:new Date().toISOString(),
  });

  if(!DRY){
    doc[AUTH_KEY]=clientEncode(JSON.stringify(next));
    const tmp=STORAGE+'.tmp';
    fs.writeFileSync(tmp,JSON.stringify(doc),'utf8');
    fs.writeFileSync(STORAGE,fs.readFileSync(tmp));
    fs.unlinkSync(tmp);
  }
  writeAuthOut(doc,next);
  say('REFRESHED '+next.expiredAt+(DRY?' (dry)':''));
})().catch(e=>fail(e.message));

function writeAuthOut(doc,auth){
  const devKey=Object.keys(doc).find(k=>k.startsWith(DEVICE_PREFIX))||'';
  const out={device:devKey.slice(DEVICE_PREFIX.length)||'',userId:auth.userId||'',
    token:auth.token||'',refreshToken:auth.refreshToken||'',raw:auth};
  try{fs.writeFileSync(AUTH_OUT,JSON.stringify(out,null,2));}catch(e){}
}

