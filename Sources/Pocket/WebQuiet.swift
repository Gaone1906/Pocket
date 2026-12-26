import Foundation

let quietScript = """
(() => {
  const Native = window.AudioContext;
  if (!Native) return;
  const kept = new Map();
  const mics = new Set();
  const nativeResume = Native.prototype.resume, nativeSuspend = Native.prototype.suspend;
  const nativeState = Object.getOwnPropertyDescriptor(BaseAudioContext.prototype, "state").get;
  const nativeConnect = AudioNode.prototype.connect, nativeDisconnect = AudioNode.prototype.disconnect;
  const quietSeconds = 10;
  let timer = null;
  const live = stream => stream.getAudioTracks().some(track => track.readyState === "live");
  const silent = entry => {
    entry.meter.getFloatTimeDomainData(entry.data);
    return entry.data.every(value => Math.abs(value) < 1e-5);
  };
  const check = () => {
    let watching = false;
    for (const [context, entry] of kept) {
      const state = nativeState.call(context);
      if (state === "closed") { kept.delete(context); continue; }
      if (state !== "running" || entry.parked) continue;
      const busy = [...mics].some(live) || entry.streams.some(live) || entry.players.some(p => !p.paused && !p.ended);
      entry.quiet = busy || !silent(entry) ? 0 : entry.quiet + 1;
      if (entry.quiet >= quietSeconds) { entry.parked = true; entry.hush = true; nativeSuspend.call(context); }
      else watching = true;
    }
    if (!watching) { clearInterval(timer); timer = null; }
  };
  const watch = () => { timer ??= setInterval(check, 1000); };
  const wake = context => {
    const entry = kept.get(context);
    if (!entry) return;
    entry.quiet = 0;
    if (entry.parked) { entry.parked = false; entry.hush = true; nativeResume.call(context); }
    watch();
  };
  class QuietAudioContext extends Native {
    constructor(...args) {
      super(...args);
      const meter = super.createAnalyser();
      meter.fftSize = 32768;
      const entry = { meter, data: new Float32Array(meter.fftSize), quiet: 0, parked: false, hush: false, streams: [], players: [] };
      kept.set(this, entry);
      super.addEventListener("statechange", event => {
        if (entry.hush) {
          if (nativeState.call(this) === (entry.parked ? "suspended" : "running")) entry.hush = false;
          event.stopImmediatePropagation();
          return;
        }
        watch();
      });
      watch();
    }
    get state() { return kept.get(this)?.parked ? "running" : nativeState.call(this); }
    resume() { const entry = kept.get(this); if (entry) { entry.parked = false; entry.quiet = 0; } watch(); return nativeResume.call(this); }
    suspend() { const entry = kept.get(this); if (entry) { entry.parked = false; entry.hush = false; } return nativeSuspend.call(this); }
    createMediaStreamSource(stream) { kept.get(this)?.streams.push(stream); wake(this); return super.createMediaStreamSource(stream); }
    createMediaElementSource(element) { kept.get(this)?.players.push(element); wake(this); return super.createMediaElementSource(element); }
  }
  Object.defineProperty(QuietAudioContext, "name", { value: "AudioContext" });
  AudioNode.prototype.connect = function (target, ...rest) {
    const entry = kept.get(this.context);
    if (entry) {
      if (target instanceof AudioDestinationNode) nativeConnect.call(this, entry.meter, ...rest.slice(0, 1));
      wake(this.context);
    }
    return nativeConnect.call(this, target, ...rest);
  };
  AudioNode.prototype.disconnect = function (...args) {
    const entry = kept.get(this.context);
    if (entry && args[0] instanceof AudioDestinationNode) { try { nativeDisconnect.call(this, entry.meter); } catch {} }
    return nativeDisconnect.apply(this, args);
  };
  for (const kind of [AudioScheduledSourceNode, AudioBufferSourceNode]) {
    if (!Object.hasOwn(kind.prototype, "start")) continue;
    const start = kind.prototype.start;
    kind.prototype.start = function (...args) { wake(this.context); return start.apply(this, args); };
  }
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function (...args) {
    for (const [context, entry] of kept) if (entry.players.includes(this)) wake(context);
    return play.apply(this, args);
  };
  const devices = navigator.mediaDevices;
  if (devices?.getUserMedia) {
    const ask = devices.getUserMedia.bind(devices);
    devices.getUserMedia = async (...args) => {
      const stream = await ask(...args);
      mics.add(stream);
      for (const context of kept.keys()) wake(context);
      return stream;
    };
  }
  window.AudioContext = QuietAudioContext;
  if (window.webkitAudioContext) window.webkitAudioContext = QuietAudioContext;
  window.__pocketQuiet = () => ({
    contexts: kept.size,
    running: [...kept.keys()].filter(c => nativeState.call(c) === "running").length,
    parked: [...kept.values()].filter(e => e.parked).length,
    players: [...document.querySelectorAll("audio,video")].filter(m => !m.paused && !m.ended).length,
    animations: document.getAnimations().filter(a => a.playState === "running").length
  });
})();
"""

let quietProbe = "typeof window.__pocketQuiet === 'function' ? JSON.stringify(window.__pocketQuiet()) : null"
