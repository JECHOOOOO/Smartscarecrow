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
      channel && !active && el('form').hidden) run('scan');
});
const service = 'b722a980-b1d7-49fe-93b7-beb667298af1';
const characteristic = service.replace('980-', '981-');
const el = id => document.getElementById(id);
const note = text => el('note').textContent = text;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
let key, device, channel, selected, active = false;
let identity, invite, db;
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
  if (/^[a-f0-9]{64}$/.test(fragment)) {
    invite=await importKey(raw(fragment));
    el('guide').textContent='Tap Connect, then choose SmartScarecrow to authorize this browser once.';
  } else if (saved) {
    key=saved.key;
    identity=saved.id;
    el('guide').textContent='This browser has a saved key. Choose SmartScarecrow in the Bluetooth window.';
  } else {
    el('guide').textContent='First time? Scan the private QR code with your phone camera and open it in Android Chrome.';
    el('legacy').hidden=false;
  }
  el('pair').disabled=!(key || invite);
}
const supported = !!navigator.bluetooth && !!window.crypto?.subtle;
if (!supported) {
  el('guide').textContent='Bluetooth is unavailable here.';
  note('Open this page in Chrome or Edge with Bluetooth enabled. This browser does not offer Web Bluetooth.');
} else init().catch(()=>note('Allow site storage in Chrome and reopen the pairing link.'));
el('file').onchange = async () => {
  key = null;
  el('pair').disabled = true;
  const file = el('file').files[0];
  if (!file || file.size !== 32) return note('Choose your SmartScarecrow.pair file.');
  key = await crypto.subtle.importKey('raw', await file.arrayBuffer(), 'AES-GCM', false, ['encrypt','decrypt']);
  el('pair').disabled = false;
  note('Ready. Select SmartScarecrow or the matching Pi device.');
};
async function rpc(action, args = {}) {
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
  clearForm();
  el('state').hidden = el('nearby').hidden = true;
  el('setup').hidden = false;
  channel = null;
  device?.gatt?.disconnect();
}
function draw(data) {
  clearForm();
  el('setup').hidden = true;
  el('current').textContent = data.name || 'Router disconnected';
  el('info').textContent = [data.ip, data.hotspot ? 'Hotspot active' : 'Check hotspot'].filter(Boolean).join(' · ');
  el('drop').hidden = !data.name;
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
    btn.disabled = active;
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
  el('pair').disabled = value || !(key || invite);
  el('file').disabled = value;
}
async function run(action,args,all=false) {
  if (active) return;
  let stage='request';
  busy(true);
  try {
    if (action === 'pair') {
      note('Select SmartScarecrow in the Bluetooth window.');
      device = await navigator.bluetooth.requestDevice(all ?
        {acceptAllDevices:true,optionalServices:[service]} :
        {filters:[{services:[service]},{name:'SmartScarecrow'}],optionalServices:[service]});
      stage='connect';
      el('help').hidden=true;
      device.ongattserverdisconnected = () => {
        if (!channel) return;
        reset();
        note('Bluetooth disconnected. Pair again to check the Pi.');
      };
      const server = await device.gatt.connect();
      stage='service';
      channel = await (await server.getPrimaryService(service)).getCharacteristic(characteristic);
      stage='authorize';
      if (invite) {
        note('Authorizing this browser…');
        const secret=crypto.getRandomValues(new Uint8Array(32));
        identity=hex(crypto.getRandomValues(new Uint8Array(16)));
        key=await importKey(secret);
        // Keep a pending key in case the radio drops after the Pi accepts it.
        await store({id:identity,key});
        await rpc('enroll',{id:identity,secret:hex(secret)});
        invite=null;
        el('guide').textContent='Browser authorized. Select SmartScarecrow to reconnect.';
      }
      action = 'scan';
    }
    note(action === 'scan' ? 'Scanning from the Pi…' : 'Waiting for the Pi…');
    let data = await rpc(action,args);
    if (data.enabled === false && action === 'scan') data = await rpc('toggle',{enabled:true});
    const end = Date.now()+180000;
    while (data.accepted || data.busy) {
      note(data.message || 'Checking Wi-Fi…');
      if (Date.now()>end) throw Error('timeout');
      data = await rpc('status',{wait:true});
    }
    if (data.error) {
      if (el('setup').hidden === false) reset();
      return note(data.error);
    }
    draw(data);
    note(action==='scan' ? 'Bluetooth connected. Scan complete.' :
      action==='join' && data.name===selected.name && data.ip ? 'Connected to '+data.name :
      action==='disconnect' && !data.name ? 'Router disconnected.' : data.message || 'Check the current connection.');
  } catch (e) {
    reset();
    if (action==='pair' && stage==='request') {
      el('help').hidden=false;
      const available=await navigator.bluetooth.getAvailability?.().catch(()=>undefined);
      note(available===false ? 'Chrome cannot access Bluetooth on this phone.' :
        'Chrome did not return a device ('+e.name+'). If no window opened, check the permissions below.');
      return;
    }
    note(stage==='service' ? 'Wi-Fi service not found. Reconnect to SmartScarecrow.' :
      stage==='connect' ? 'Bluetooth connection failed. Move closer to the Pi and retry.' :
      invite ? 'Pairing incomplete. Check Bluetooth and retry. If the code was used, reload to try the saved key.' :
      'Could not verify the Pi. Check Bluetooth and reconnect. A new browser needs a fresh QR code.');
  } finally { busy(false); }
}
el('pair').onclick = () => run('pair');
el('all').onclick = () => run('pair',{},true);
el('scan').onclick = () => run('scan');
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
window.addEventListener('pagehide',reset);
}
