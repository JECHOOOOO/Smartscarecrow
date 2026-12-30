'use strict';
if (window.top === window) {
  location.replace('/?piwifi=1' + location.hash);
} else {
document.querySelector('header a').onclick = event => {
  event.preventDefault();
  parent.postMessage('sc-back',location.origin);
};
window.addEventListener('message',event=>{
  if (event.source===parent && event.origin===location.origin && event.data==='sc-visible' &&
      ready && !active && el('form').hidden) {
    // Reopening the same panel should preserve its live controls and scroll.
    // Explicit refresh buttons always call resume directly.
    if (performance.now() < reuseUntil && (remote || device?.gatt.connected)) return;
    attempts=0;
    resume();
  }
});
const service = 'b722a980-b1d7-49fe-93b7-beb667298af1';
const characteristic = service.replace('980-', '981-');
const el = id => document.getElementById(id);
const note = text => el('note').textContent = text;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
let key, device, channel, selected, active = false;
let identity, invite, db;
let ready=false, remote=false, last, savedDevice;
let reuseUntil=0;
const cacheName='sc-recent-wifi';
function recent() {
  try {
    const data=JSON.parse(sessionStorage.getItem(cacheName));
    if (data && Date.now()-data.time<300000) return data;
  } catch (_) {}
}
function showRecent() {
  const data=recent();
  if (data) draw(data,true);
  else el('state').hidden=el('nearby').hidden=true;
}
let retryTimer, attempts=0;
function visible() {
  return !document.hidden && !!window.frameElement?.getClientRects().length;
}
function schedule() {
  clearTimeout(retryTimer);
  if (!key || invite || !supported || attempts>=4 || !visible()) return;
  retryTimer=setTimeout(()=>wake(false),[1200,3000,6000,12000][attempts++]);
}
function wake(fresh=true) {
  if (!ready || active || !visible() || !el('form').hidden || invite || !key ||
      (channel && device?.gatt.connected)) return;
  if (fresh) attempts=0;
  resume();
}
function offerScan() {
  el('setup').hidden=false;
  el('pair').hidden=false;
  el('retry').hidden=true;
  el('guide').textContent=!supported ? 'Open in Android Chrome and enable Bluetooth.' :
    'Choose SmartScarecrow in the Bluetooth list. No Wi-Fi change needed on your phone.';
  el('scan').hidden=!!last;
  el('pair').textContent='Scan Wi-Fi';
  note('');
}
async function resume(manual=false) {
  if (active) return;
  clearTimeout(retryTimer);
  el('retry').hidden=true;
  if (channel && device?.gatt.connected) return run('scan');
  if (remote && parent.scWifiRequest && !key && !invite) return run('scan');
  el('setup').hidden=true;
  showRecent();
  if (supported && (key || invite)) {
    if (manual===true) return run('pair');
    busy(true);
    note('Finding the Pi via Bluetooth�');
    let known=device;
    try {
      if (!known) {
        const devices=await navigator.bluetooth.getDevices?.() || [];
        known=devices.find(d=>d.id===savedDevice) ||
          (!savedDevice && devices.find(d=>d.name==='SmartScarecrow'));
      }
    } catch (_) {}
    busy(false);
    if (known) return run('pair',undefined,false,known);
    if (!invite && parent.scWifiRequest) {
      // Chrome may require a gesture. Keep the Bluetooth choice immediately available.
      el('local').hidden=false;
      el('local').textContent='Check online instead';
    }
    remote=false;
    return offerScan();
  }
  if (!key && !invite) {
    note('');
    el('pairing').open=true;
    el('pair').hidden=true;
    el('retry').hidden=false;
    el('retry').textContent='Check online instead';
    return;
  }
  return onlineScan();
}
async function onlineScan() {
  if (active) return;
  el('local').hidden=true;
  remote=true;
  return run('scan');
}
async function useCode(code,replace=false) {
  if (identity && !(await store())?.pending && !replace && !confirm('Replace your current pairing?')) return resume();
  invite=await importKey(raw(code));
  reset();
  el('help').hidden=el('legacy').hidden=el('retry').hidden=true;
  el('nearby').hidden=el('state').hidden=true;
  el('pairing').open=false;
  el('qrnote').textContent='QR code read. Each invitation works once and expires after one hour.';
  busy(false);
  await resume();
}
const hex = bytes => Array.from(bytes,x=>x.toString(16).padStart(2,'0')).join('');
const raw = str => Uint8Array.from(str.match(/../g),x=>parseInt(x,16));
const importKey = bytes => crypto.subtle.importKey('raw',bytes,'AES-GCM',false,['encrypt','decrypt']);
const fragment = location.hash.slice(1);
if (fragment) history.replaceState(null,'',location.pathname);
function store(value) {
  return new Promise((resolve,reject)=>{
    const tx = db.transaction('phones',value?'readwrite':'readonly');
    const table = tx.objectStore('phones');
    const req = value ? table.put(value,'pi') : table.get('pi');
    tx.oncomplete = ()=>resolve(req.result);
    tx.onabort = ()=>reject(tx.error);
  });
}
async function init() {
  db = await new Promise((resolve,reject)=>{
    const req=indexedDB.open('smart-scarecrow-ble',1);
    req.onupgradeneeded=()=>req.result.createObjectStore('phones');
    req.onsuccess=()=>resolve(req.result);
    req.onerror=()=>reject(req.error);
  });
  const saved=await store();
  if (saved) {
    key=saved.key;
    identity=saved.id;
    savedDevice=saved.deviceId;
  }
  ready=true;
  el('pairing').hidden=false;
  el('pairing').querySelector('summary').textContent=saved?'Change pairing':'Pair with a QR code';
  el('legacy').hidden=!!saved;
  busy(false);
  if (/^[a-f0-9]{64}$/.test(fragment) && supported) return useCode(fragment);
  await resume();
}
const supported = !!navigator.bluetooth && !!window.crypto?.subtle;
init().catch(()=>{ready=true;busy(false);el('setup').hidden=false;note('Allow site storage and reopen Pi Wi-Fi.');});
el('upload').onclick = () => el('qr').click();
el('camera').onclick = () => el('photo').click();
el('photo').onchange = el('qr').onchange = async event => {
  const input=event.target;
  const file=input.files[0];
  input.value='';
  if (!file || active) return;
  const hint = el('qrnote');
  if (!supported) {
    hint.textContent='Open this page in Android Chrome with Bluetooth enabled.';
    return;
  }
  if (!['image/png','image/jpeg','image/webp'].includes(file.type) || file.size > 12000000) {
    hint.textContent='Choose a PNG, JPG or WebP image up to 12 MB.';
    return;
  }
  busy(true);
  hint.textContent='Reading QR code…';
  let image;
  try {
    image=await createImageBitmap(file);
    const scale=Math.min(1,1600/Math.max(image.width,image.height));
    const canvas=document.createElement('canvas');
    canvas.width=Math.round(image.width*scale);
    canvas.height=Math.round(image.height*scale);
    const ctx=canvas.getContext('2d',{alpha:false});
    ctx.fillStyle='white';
    ctx.fillRect(0,0,canvas.width,canvas.height);
    ctx.drawImage(image,0,0,canvas.width,canvas.height);
    const pixels=ctx.getImageData(0,0,canvas.width,canvas.height);
    const code=window.jsQR(pixels.data,canvas.width,canvas.height);
    if (!code) {
      hint.textContent='No QR code found. Choose the original image or a clearer screenshot.';
      return;
    }
    const match=/^https:\/\/smartscarecrow\.vercel\.app\/pi-bluetooth\.html#([0-9a-f]{64})$/.exec(code.data);
    if (!match) {
      hint.textContent='This is not a SmartScarecrow pairing QR code.';
      return;
    }
    if (identity && !(await store())?.pending && !confirm('Use a new invitation? Keep your current pairing unless you need to replace it.')) {
      hint.textContent='Keeping your saved pairing.';
      return;
    }
    await useCode(match[1],true);
  } catch (_) {
    hint.textContent='Unable to read this image. Try the original pairing PNG.';
  } finally {
    image?.close();
    busy(false);
  }
};
el('file').onchange = async () => {
  if (active || identity) return;
  const file = el('file').files[0];
  if (!file || file.size !== 32) return note('Choose your SmartScarecrow.pair file.');
  key = await crypto.subtle.importKey('raw', await file.arrayBuffer(), 'AES-GCM', false, ['encrypt','decrypt']);
  el('pairing').open=false;
  busy(false);
  await resume();
};
async function rpc(action, args = {}) {
  if (remote) return JSON.parse(await parent.scWifiRequest(JSON.stringify({action,args})));
  const link = channel;
  const send = bytes => link.writeValueWithResponse(Uint8Array.from(bytes));
  const read = async () => {
    const v = await link.readValue();
    return new Uint8Array(v.buffer, v.byteOffset, v.byteLength).slice();
  };
  const enrolling = action === 'enroll';
  await send(enrolling ? [73] : identity ? [75,...raw(identity)] : [72]);
  const additionalData = await read();
  if (additionalData.length !== 16) throw Error('challenge');
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const body = new TextEncoder().encode(JSON.stringify(enrolling ? {action,...args} : {action,args}));
  const cipher = await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData},enrolling ? invite : key,body);
  const packet = new Uint8Array([...iv,...new Uint8Array(cipher)]);
  for (let i=0;i<packet.length;i+=19)
    await send([i+19>=packet.length ? 69 : 68,...packet.slice(i,i+19)]);
  let first;
  for (let i=0;i<68;i++) {
    await sleep(i===0 ? 85 : i<4 ? 160 : 350);
    first = await read();
    if (first.length > 2) break;
  }
  const size = first[0]*256+first[1];
  if (size < 28 || size > 48000) throw Error('invalid response');
  const result = new Uint8Array(size+2);
  result.set(first);
  for (let i=1;i*480<result.length;i++) {
    await send([80,i]);
    result.set(await read(),i*480);
  }
  const plain = await crypto.subtle.decrypt({name:'AES-GCM',iv:result.slice(2,14),additionalData},key,result.slice(14));
  return JSON.parse(new TextDecoder().decode(plain));
}
function clearForm() {
  el('password').value = '';
  el('form').hidden = true;
  el('nearby').hidden = false;
  el('state').hidden = false;
}
function reset() {
  reuseUntil=0;
  clearForm();
  remote=false;
  showRecent();
  el('setup').hidden = false;
  el('retry').hidden=true;
  if (key || invite) offerScan();
  else el('setup').hidden=true;
  el('local').hidden=true;
  channel = null;
  device?.gatt?.disconnect();
}
function draw(data,stale=false) {
  reuseUntil=stale ? 0 : performance.now()+60000;
  last=stale;
  el('scan').hidden=false;
  el('retry').hidden=true;
  el('local').hidden=stale || !remote || !(key || invite) || !supported;
  if (!stale) {
    attempts=0;
    clearTimeout(retryTimer);
    el('pairing').open=false;
    el('local').textContent='Use Bluetooth';
    try {
      const networks=data.networks.map(({name,available,signal,saved})=>({name,available,signal,saved}));
      sessionStorage.setItem(cacheName,JSON.stringify({name:data.name,networks,time:Date.now()}));
    } catch (_) {}
  }
  clearForm();
  el('setup').hidden = true;
  el('route').textContent=stale?'Last scan':remote?'Online · Pi':'Bluetooth · Local';
  el('listTitle').textContent=stale?'Recent Wi-Fi':'Available Wi-Fi';
  el('current').textContent = data.name || (stale?'Last scan':'Router disconnected');
  el('info').textContent = stale?'Last known connection · Refresh to verify':[data.ip, data.hotspot ? 'Hotspot active' : 'Check hotspot'].filter(Boolean).join(' · ');
  el('drop').hidden = stale || !data.name;
  const list = el('list');
  list.replaceChildren();
  for (const n of data.networks) {
    if (!n.available || n.name === data.name) continue;
    const btn = document.createElement('button');
    const title = document.createElement('span');
    title.textContent = n.name;
    const detail = document.createElement('small');
    detail.textContent = (n.saved ? 'Saved · ' : '') + n.signal + '%';
    btn.append(title,detail);
    btn.disabled = active || stale;
    btn.onclick = () => {
      selected = n;
      el('nearby').hidden = el('state').hidden = true;
      el('form').hidden = false;
      el('target').textContent = n.name;
      el('password').value = '';
      el('pwlabel').hidden = !!n.saved;
      el('change').hidden = !n.saved;
      el('saved').textContent = n.saved ? 'Saved on the Pi. Tap Connect to reuse the password. ' : 'Saved on the Pi after a successful connection.';
      if (!n.saved) el('password').focus();
      note('');
    };
    list.append(btn);
  }
  if (!list.children.length) list.textContent = 'No other compatible networks found.';
}
function busy(value) {
  active = value;
  document.querySelectorAll('button').forEach(b => b.disabled = value);
  if (last) el('list').querySelectorAll('button').forEach(b=>b.disabled=true);
  el('pair').disabled = value || !supported || !(key || invite);
  el('pair').hidden = !(key || invite);
  el('file').disabled = value;
}
async function run(action,args,all=false,known=null) {
  if (active) return;
  clearTimeout(retryTimer);
  let stage='request';
  busy(true);
  try {
    if (action === 'pair') {
      note(known?'Connecting via Bluetooth�':'Select SmartScarecrow in the Bluetooth window.');
      remote=false;
      device = known || await navigator.bluetooth.requestDevice(all ?
        {acceptAllDevices:true,optionalServices:[service]} :
        {filters:[{services:[service]},{name:'SmartScarecrow'}],optionalServices:[service]});
      stage='connect';
      el('help').hidden=true;
      const connectedDevice=device;
      device.ongattserverdisconnected = () => {
        if (!channel || device!==connectedDevice) return;
        reset();
        if (!active) schedule();
      };
      const server = known ? await Promise.race([device.gatt.connect(),
        sleep(4500).then(()=>{throw Error('Reconnect timeout');})]) : await device.gatt.connect();
      stage='service';
      channel = await (await server.getPrimaryService(service)).getCharacteristic(characteristic);
      stage='authorize';
      if (invite) {
        note('Authorizing this browser…');
        const secret=crypto.getRandomValues(new Uint8Array(32));
        identity=hex(crypto.getRandomValues(new Uint8Array(16)));
        key=await importKey(secret);
        // Keep a pending key in case the radio drops after the Pi accepts it.
        const previous=await store();
        if (!previous || previous.pending) await store({id:identity,key,deviceId:device.id,pending:true});
        try {
          await rpc('enroll',{id:identity,secret:hex(secret)});
        } catch (error) {
          if (previous && !previous.pending) {
            identity=previous.id;
            key=previous.key;
            invite=null;
          }
          el('qrnote').textContent='Pairing not confirmed. Check Bluetooth or upload a fresh unused QR code.';
          throw error;
        }
        await store({id:identity,key,deviceId:device.id});
        invite=null;
        el('qrnote').textContent='This browser is authorized. No need to upload again.';
        el('pairing').querySelector('summary').textContent='Change pairing';
      }
      action = 'scan';
    }
    note(action === 'scan' ? 'Scanning from the Pi…' : 'Waiting for the Pi…');
    let data = await rpc(action,args);
    if (remote && data.error && action==='scan') {
      reset();
      return note(data.error);
    }
    if (data.enabled === false && action === 'scan' && !remote) data = await rpc('toggle',{enabled:true});
    const end = Date.now()+180000;
    while (data.accepted || data.busy) {
      note(data.message || 'Checking Wi-Fi…');
      if (Date.now()>end) throw Error('timeout');
      data = await rpc('status',{wait:true});
    }
    if (data.error) {
      reset();
      return note(data.error);
    }
    if (!remote && identity && ((await store())?.pending || savedDevice!==device.id)) {
      savedDevice=device.id;
      await store({id:identity,key,deviceId:device.id});
    }
    draw(data);
    note(action==='scan' ? '' :
      action==='join' && data.name===selected.name && data.ip ? 'Connected to '+data.name :
      action==='disconnect' && !data.name ? 'Router disconnected.' : data.message || 'Check the current connection.');
  } catch (e) {
    const online = remote;
    reset();
    if (online) {
      el('retry').hidden=!!key;
      return note('Online connection unavailable. Use Bluetooth near the Pi.');
    }
    if (known && !invite && (action==='scan' || action==='pair')) {
      schedule();
      if(parent.scWifiRequest){el('local').hidden=false;el('local').textContent='Check online instead';}
      return note('Waiting for the Pi. Keep Bluetooth on.');
    }
    if (action==='pair' && stage==='request') {
      if(e.name==='NotFoundError') return note('No Bluetooth device selected.');
      el('help').hidden=false;
      const available=await navigator.bluetooth.getAvailability?.().catch(()=>undefined);
      note(available===false ? 'Chrome cannot access Bluetooth on this phone.' :
        'Chrome did not return a device ('+e.name+'). If no window opened, check the permissions below.');
      return;
    }
    if (invite) el('pairing').open=true;
    note(stage==='service' ? 'Wi-Fi service not found. Reconnect to SmartScarecrow.' :
      stage==='connect' ? 'Bluetooth connection failed. Move closer to the Pi and retry.' :
      invite ? 'Pairing incomplete. Check Bluetooth and retry. If the code was used, reload to try the saved key.' :
      'Could not verify the Pi. Check Bluetooth and reconnect. A new browser needs a fresh QR code.');
  } finally { busy(false); }
}
el('pair').onclick = () => run('pair');
el('local').onclick = () => remote ? run('pair') : onlineScan();
el('retry').onclick = onlineScan;
el('all').onclick = () => run('pair',{},true);
el('scan').onclick = () => remote ? run('scan') : resume(!device);
el('cancel').onclick = clearForm;
el('change').onclick = () => {
  el('pwlabel').hidden = false;
  el('change').hidden = true;
  el('saved').textContent = 'The new password is saved only after connecting.';
  el('password').focus();
};
el('drop').onclick = () => { if (confirm('Disconnect the Pi from its router?')) run('disconnect'); };
el('join').onclick = () => {
  const password = el('pwlabel').hidden ? '' : el('password').value;
  const len = new TextEncoder().encode(password).length;
  if (!el('pwlabel').hidden && (len<8 || len>63)) return note('Use an 8–63 byte WPA2 password.');
  el('password').value = '';
  run('join',{key:selected.key,password});
};
navigator.bluetooth?.addEventListener?.('availabilitychanged',event=>{
  if (event.value) wake();
});
document.addEventListener('visibilitychange',()=>wake());
window.addEventListener('pageshow',event=>{if(event.persisted) wake();});
window.addEventListener('pagehide',()=>{clearTimeout(retryTimer);reset();});
}
