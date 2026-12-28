'use strict';
const service = 'b722a980-b1d7-49fe-93b7-beb667298af1';
const characteristic = service.replace('980-', '981-');
const el = id => document.getElementById(id);
const note = text => el('note').textContent = text;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
let key, device, channel, selected, active = false;
const supported = !!navigator.bluetooth && !!window.crypto?.subtle;
if (!supported) {
  el('file').disabled = true;
  note('Open this page in Chrome or Edge with Bluetooth enabled. This browser does not offer Web Bluetooth.');
}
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
  await send([72]);
  const additionalData = await read();
  if (additionalData.length !== 16) throw Error('challenge');
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const body = new TextEncoder().encode(JSON.stringify({action,args}));
  const cipher = await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData},key,body);
  const packet = new Uint8Array([...iv,...new Uint8Array(cipher)]);
  for (let i=0;i<packet.length;i+=19)
    await send([i+19>=packet.length ? 69 : 68,...packet.slice(i,i+19)]);
  let first;
  for (let i=0;i<65;i++) {
    await sleep(350);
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
      el('saved').textContent = n.saved ? 'Leave blank to use the saved password.' : '';
      el('password').focus();
      note('');
    };
    list.append(btn);
  }
  if (!list.children.length) list.textContent = 'No other compatible networks found.';
}
function busy(value) {
  active = value;
  document.querySelectorAll('button').forEach(b => b.disabled = value);
  el('pair').disabled = value || !key;
  el('file').disabled = value;
}
async function run(action,args) {
  if (active) return;
  busy(true);
  try {
    if (action === 'pair') {
      device = await navigator.bluetooth.requestDevice({filters:[{services:[service]}]});
      device.ongattserverdisconnected = () => {
        if (!channel) return;
        reset();
        note('Bluetooth disconnected. Pair again to check the Pi.');
      };
      const server = await device.gatt.connect();
      channel = await (await server.getPrimaryService(service)).getCharacteristic(characteristic);
      action = 'scan';
    }
    note(action === 'scan' ? 'Scanning from the Pi…' : 'Waiting for the Pi…');
    let data = await rpc(action,args);
    if (data.enabled === false && action === 'scan') data = await rpc('toggle',{enabled:true});
    const end = Date.now()+90000;
    while (data.accepted || data.busy) {
      note(data.message || 'Checking Wi-Fi…');
      if (Date.now()>end) throw Error('timeout');
      await sleep(1800);
      data = await rpc('status');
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
    note(e.name==='NotFoundError' ? 'No Pi selected. Check Bluetooth and try again.' :
      'Could not verify the Pi. Check the pairing file and Bluetooth, then reconnect to see the current Wi-Fi.');
  } finally { busy(false); }
}
el('pair').onclick = () => run('pair');
el('scan').onclick = () => run('scan');
el('cancel').onclick = clearForm;
el('drop').onclick = () => { if (confirm('Disconnect the Pi from its router?')) run('disconnect'); };
el('join').onclick = () => {
  const password = el('password').value;
  const len = new TextEncoder().encode(password).length;
  if (!(selected.saved && !len) && (len<8 || len>63)) return note('Use an 8–63 byte WPA2 password.');
  el('password').value = '';
  run('join',{key:selected.key,password});
};
window.addEventListener('pagehide',reset);
