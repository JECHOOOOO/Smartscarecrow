// Keep the same document and GATT connection across dashboard navigation.
(() => {
  let panel, frame;
  const direct = new URLSearchParams(location.search).has('piwifi');
  const invitation = direct && /^#[a-f0-9]{64}$/.test(location.hash) ? location.hash : '';
  if (direct) history.replaceState(history.state, '', '/');
  window.scSeasonRequest = async input => {
    if(frame?.contentWindow?.scSeason) {
      try {return await frame.contentWindow.scSeason(input);} catch (_) {}
    }
    return window.scWifiRequest(JSON.stringify({action:'season',args:JSON.parse(input)}));
  };
  function open() {
    if (!panel) {
      panel = document.createElement('dialog');
      panel.style.cssText = 'border:0;padding:0;margin:0;width:100%;height:100%;max-width:none;max-height:none;background:#0e211c';
      panel.setAttribute('aria-label','Pi Wi-Fi');
      frame = document.createElement('iframe');
      frame.title = 'Bluetooth Wi-Fi';
      frame.allow = "bluetooth 'self'; camera 'self'";
      frame.style.cssText = 'display:block;border:0;width:100%;height:100%';
      frame.src = '/pi-bluetooth.html?v=14' + invitation;
      panel.append(frame);
      document.body.append(panel);
      panel.addEventListener('close',()=>frame.contentWindow.postMessage('sc-hidden',location.origin));
      panel.addEventListener('cancel',event=>{event.preventDefault();back();});
    }
    if (panel.open) return;
    history.pushState({...history.state,scWifi:true},'',location.href);
    panel.showModal();
    frame.contentWindow.postMessage('sc-visible',location.origin);
  }
  function back() {
    if (!panel?.open) return;
    if (history.state?.scWifi) history.back();
    else panel.close();
  }
  window.addEventListener('popstate', event=>{
    if (!panel) return;
    if (event.state?.scWifi) {
      event.stopImmediatePropagation();
      if (!panel.open) panel.showModal();
      frame.contentWindow.postMessage('sc-visible',location.origin);
    } else if (panel.open) {
      event.stopImmediatePropagation();
      panel.close();
    }
  },true);
  window.addEventListener('message',event=>{
    if (event.origin===location.origin && event.source===frame?.contentWindow && event.data==='sc-back') back();
  });
  window.addEventListener('sc-open-bluetooth',open);
  if (direct) open();
})();
