// Runs inside every page, before the page's own code. Keeps track of what makes sound there, and
// puts it on the speaker the app chose. Until a tab is moved it only watches.
(() => {
  const name = Symbol.for("exgota router");
  if (window[name]) return;

  const media = HTMLMediaElement.prototype;
  const nativeVolume = Object.getOwnPropertyDescriptor(media, "volume");
  const nativeSetSink = media.setSinkId;
  const nativeSetContextSink = window.AudioContext?.prototype.setSinkId;
  const listDevices = navigator.mediaDevices?.enumerateDevices.bind(navigator.mediaDevices);

  const known = new Set();         // WeakRefs to players and audio contexts
  const seen = new WeakSet();
  const place = new WeakMap();     // "moving", "there" or "failed"
  const pageSink = new WeakMap();  // the speaker the page itself asked for
  const pageVolume = new WeakMap();
  let isKnown = false, isPatched = false;
  let speaker = null, device = "", gain = 1;
  let latest = 0;

  const isPlayer = item => item instanceof HTMLMediaElement;
  const setSink = (item, id) => (isPlayer(item) ? nativeSetSink : nativeSetContextSink).call(item, id);

  function notice(item) {
    if (seen.has(item)) return;
    seen.add(item);
    known.add(new WeakRef(item));
    if (isPatched) remember(item);
  }

  function remember(item) {
    pageSink.set(item, item.sinkId ?? "");
    if (isPlayer(item)) pageVolume.set(item, nativeVolume.get.call(item));
  }

  function applyVolume(player) {
    // Silent on the way to its speaker, so nothing is heard from the wrong one first.
    nativeVolume.set.call(player, place.get(player) === "moving" ? 0 : pageVolume.get(player) * gain);
  }

  // Something started. A page can reach other speakers only while the extension briefly allows it,
  // so when this fails the extension is asked to come and do it.
  async function started(item) {
    notice(item);
    if ((isKnown && !speaker) || place.has(item)) return;
    if (speaker) {
      place.set(item, "moving");
      if (isPlayer(item)) applyVolume(item);
      if (device && await move(item)) return;
    }
    document.dispatchEvent(new CustomEvent("exgota-router-sound"));
  }

  async function move(item) {
    try {
      await setSink(item, speaker ? device : pageSink.get(item) ?? "");
      place.set(item, "there");
      if (isPlayer(item)) applyVolume(item);
      return true;
    } catch {
      return false;
    }
  }

  async function send(wantedSpeaker, wantedGain) {
    const turn = ++latest;
    isKnown = true;
    document.querySelectorAll("audio, video").forEach(notice);
    if (!isPatched && (wantedSpeaker || wantedGain !== 1)) patch();
    if (!isPatched) return {items: 0, moved: 0};
    const items = [];
    for (const reference of known) {
      const item = reference.deref();
      if (!item || item.state === "closed") known.delete(reference); else items.push(item);
    }

    let id = "";
    if (wantedSpeaker) {
      const outputs = ((await listDevices?.()) ?? []).filter(output => output.kind === "audiooutput");
      // macOS kept this one waiting, and a newer one has taken over.
      if (turn !== latest) return {items: items.length, moved: 0};
      id = outputs.find(({label, deviceId}) => deviceId !== "default" && deviceId !== "communications"
        && (label === wantedSpeaker || label.startsWith(wantedSpeaker + " (")))?.deviceId ?? "";
    }
    const isSame = wantedSpeaker === speaker && id === device;
    [speaker, device, gain] = [wantedSpeaker, id, wantedGain];

    const moved = await Promise.all(items.map(async item => {
      if (isSame && place.get(item) === "there") {
        if (isPlayer(item)) applyVolume(item);
        return true;
      }
      if ((!speaker || device) && await move(item)) return true;
      place.set(item, "failed");
      if (isPlayer(item)) applyVolume(item);
      return false;
    }));
    if (!speaker) items.forEach(item => place.delete(item));
    return {items: items.length, moved: moved.filter(Boolean).length};
  }

  // From the first move on, the page keeps seeing its own volume and its own speaker choice (Meet
  // has a menu for that), which come back when the tab is put back.
  function patch() {
    isPatched = true;
    for (const reference of known) if (reference.deref()) remember(reference.deref());
    Object.defineProperty(media, "volume", {
      ...nativeVolume,
      get() { return pageVolume.get(this) ?? nativeVolume.get.call(this); },
      set(value) {
        nativeVolume.set.call(this, value); // throws for a value that is out of range
        if (!pageVolume.has(this)) return;
        pageVolume.set(this, Number(value));
        applyVolume(this);
      },
    });
    const keepChoice = (prototype, native) => {
      prototype.setSinkId = function setSinkId(id) {
        pageSink.set(this, id);
        return speaker ? Promise.resolve() : native.call(this, id);
      };
    };
    keepChoice(media, nativeSetSink);
    if (nativeSetContextSink) keepChoice(AudioContext.prototype, nativeSetContextSink);
  }

  media.play = new Proxy(media.play, {
    apply(target, player, values) {
      if (isPlayer(player)) started(player);
      return Reflect.apply(target, player, values);
    },
  });
  document.addEventListener("play", event => { if (isPlayer(event.target)) started(event.target); }, true);
  if (nativeSetContextSink) {
    const observed = new Proxy(window.AudioContext, {
      construct(target, values, caller) {
        const context = Reflect.construct(target, values, caller);
        started(context);
        return context;
      },
    });
    window.AudioContext = observed;
    if (window.webkitAudioContext) window.webkitAudioContext = observed;
  }

  // While the extension has the microphone setting open, a page that wants the microphone waits, so
  // it is answered by the person's own setting and not by ours.
  let gate = null;
  function hold() {
    if (gate || !window.MediaDevices) return;
    gate = Promise.withResolvers();
    const {promise} = gate, original = MediaDevices.prototype.getUserMedia;
    MediaDevices.prototype.getUserMedia = async function getUserMedia(...values) {
      await promise;
      return original.apply(this, values);
    };
    gate.restore = () => { MediaDevices.prototype.getUserMedia = original; };
  }
  function release() {
    gate?.restore();
    gate?.resolve();
    gate = null;
  }

  Object.defineProperty(window, name, {value: Object.freeze({send, hold, release})});
})();
