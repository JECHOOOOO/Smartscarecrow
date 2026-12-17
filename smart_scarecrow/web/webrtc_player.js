// Lightweight vanilla-ICE WebRTC viewer helper for Smart Scarecrow Flutter Web.
// Uses Firestore solely for SDP handshake; video flows peer-to-peer (0 Firestore video storage).
(function () {
  const STUN_SERVERS = [
    {
      urls: [
        'stun:stun.l.google.com:19302',
        'stun:stun1.l.google.com:19302',
        'stun:stun.cloudflare.com:3478',
      ],
    },
  ];

  const sessions = new Map();

  function waitForIceGathering(pc, timeoutMs) {
    if (pc.iceGatheringState === 'complete') {
      return Promise.resolve();
    }
    return new Promise((resolve) => {
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        pc.removeEventListener('icegatheringstatechange', onState);
        resolve();
      };
      const onState = () => {
        if (pc.iceGatheringState === 'complete') {
          finish();
        }
      };
      const timer = setTimeout(finish, timeoutMs);
      pc.addEventListener('icegatheringstatechange', onState);
    });
  }

  window.scarecrowWebRTC = {
    async createSession(sessionKey, videoEl, onStateChange, onDetections) {
      this.closeSession(sessionKey);

      const pc = new RTCPeerConnection({ iceServers: STUN_SERVERS });
      let dc = null;
      try {
        dc = pc.createDataChannel('detections');
        dc.onmessage = (event) => {
          try {
            if (typeof onDetections === 'function' && typeof event.data === 'string') {
              onDetections(event.data);
            }
          } catch (_) {}
        };
      } catch (_) {}
      sessions.set(sessionKey, { pc, videoEl, dc });

      const notify = (state) => {
        try {
          if (typeof onStateChange === 'function') {
            onStateChange(String(state));
          }
        } catch (_) {}
      };

      videoEl.onplaying = () => notify('connected');
      videoEl.onloadeddata = () => notify('connected');

      pc.ontrack = (event) => {
        try {
          const stream =
            event.streams && event.streams.length > 0
              ? event.streams[0]
              : new MediaStream([event.track]);
          videoEl.srcObject = stream;
          videoEl.muted = true;
          videoEl.playsInline = true;
          const playPromise = videoEl.play();
          if (playPromise && typeof playPromise.catch === 'function') {
            playPromise.catch(() => {});
          }
        } catch (_) {}
      };

      pc.onconnectionstatechange = () => {
        notify(pc.connectionState || 'connecting');
      };

      pc.oniceconnectionstatechange = () => {
        const s = pc.iceConnectionState;
        if (s === 'connected' || s === 'completed') {
          notify('connected');
        } else if (s === 'failed' || s === 'closed') {
          notify('failed');
        }
      };

      pc.addTransceiver('video', { direction: 'recvonly' });
      const offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      await waitForIceGathering(pc, 2500);

      const desc = pc.localDescription;
      if (!desc || !desc.sdp) {
        throw new Error('Failed to generate local WebRTC offer SDP.');
      }
      return JSON.stringify({ sdp: desc.sdp, type: desc.type || 'offer' });
    },

    async applyAnswer(sessionKey, answerSdp, answerType) {
      const entry = sessions.get(sessionKey);
      if (!entry || !entry.pc) {
        return;
      }
      await entry.pc.setRemoteDescription({
        type: answerType || 'answer',
        sdp: answerSdp,
      });
    },

    closeSession(sessionKey) {
      const entry = sessions.get(sessionKey);
      if (!entry) return;
      sessions.delete(sessionKey);
      try {
        if (entry.dc) {
          entry.dc.onmessage = null;
          entry.dc.close();
        }
      } catch (_) {}
      try {
        entry.pc.ontrack = null;
        entry.pc.onconnectionstatechange = null;
        entry.pc.oniceconnectionstatechange = null;
        entry.pc.close();
      } catch (_) {}
      try {
        if (entry.videoEl) {
          entry.videoEl.onplaying = null;
          entry.videoEl.onloadeddata = null;
          entry.videoEl.srcObject = null;
        }
      } catch (_) {}
    },
  };
})();
