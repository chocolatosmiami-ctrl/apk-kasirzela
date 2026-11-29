// Node backend helpers matching the existing DOKU Checkout and QRIS SNAP protocols.
import {createHash,createHmac,sign,timingSafeEqual} from 'node:crypto';
const bounded=(value,max)=>typeof value==='string'&&value.length>0&&value.length<=max&&!/[\r\n]/.test(value);
export function nonSnapSignature({clientId,requestId,timestamp,target,secret,rawBody}) {
 if(!bounded(clientId,128)||!bounded(requestId,128)||!bounded(timestamp,40)||!Number.isFinite(Date.parse(timestamp))||
 !bounded(target,512)||!target.startsWith('/')||!bounded(secret,1024))throw new Error('DOKU_SIGNATURE_CONFIG_INVALID');
 let text=`Client-Id:${clientId}\nRequest-Id:${requestId}\nRequest-Timestamp:${timestamp}\nRequest-Target:${target}`;
 if(rawBody!==undefined){const bytes=Buffer.from(rawBody);if(bytes.length>32768)throw new Error('BODY_TOO_LARGE');text+='\nDigest:'+createHash('sha256').update(bytes).digest('base64');}
 return 'HMACSHA256='+createHmac('sha256',secret).update(text).digest('base64');
}
export function verifyNonSnapNotification({headers,clientId,secret,target,rawBody}) {
 const get=name=>typeof headers?.get==='function'?headers.get(name):headers?.[name.toLowerCase()];
 try {
  if(get('client-id')!==clientId||rawBody===undefined)return false;
  const received=get('signature');if(typeof received!=='string'||!/^HMACSHA256=[A-Za-z0-9+/]{43}=$/.test(received))return false;
  const expected=nonSnapSignature({clientId,secret,target,rawBody,requestId:get('request-id'),timestamp:get('request-timestamp')});
  const a=Buffer.from(received),b=Buffer.from(expected);return a.length===b.length&&timingSafeEqual(a,b);
 }catch{return false;}
}
export function snapSymmetricSignature({method,target,accessToken,rawBody,timestamp,secret}) {
 if(!bounded(method,12)||!bounded(target,512)||!target.startsWith('/')||!bounded(accessToken,8192)||!bounded(timestamp,40)||!bounded(secret,1024))throw new Error('DOKU_SNAP_CONFIG_INVALID');
 if(Buffer.byteLength(rawBody)>32768)throw new Error('BODY_TOO_LARGE');
 // Minify JSON syntax while preserving spaces inside customer names and values.
 const body=JSON.stringify(JSON.parse(rawBody));
 const hash=createHash('sha256').update(body).digest('hex').toLowerCase();
 return createHmac('sha512',secret).update(`${method.toUpperCase()}:${target}:${accessToken}:${hash}:${timestamp}`).digest('base64');
}
export function snapTokenSignature(clientId,timestamp,privateKey) {
 if(!bounded(clientId,128)||!bounded(timestamp,40))throw new Error('DOKU_SNAP_CONFIG_INVALID');
 return sign('RSA-SHA256',Buffer.from(clientId+'|'+timestamp),privateKey).toString('base64');
}
