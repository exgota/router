// Runs inside every page, before the page's own code. Keeps track of what makes sound there, and
// puts it on the speaker the app chose. Until a tab is moved it only watches.
//
// Chrome checks whether a page may use a speaker each time a player opens it. That is not only when
// the page starts one, but also for its next track and after a long pause. A page may do so only
// while the extension briefly allows it, and at any other time the player goes silent for good. So
// a player always opens on the Mac's own speaker, without a sound, and is moved from there.
//
// An audio context, with which a page mixes its own sound, does not even survive the end of that
// moment. So its sound goes through a hidden player of ours, which does.
(() => {
  const name = Symbol.for("exgota router 2");
  if (window[name]) return;

  const media = HTMLMediaElement.prototype;
  const describe = (prototype, key) => Object.getOwnPropertyDescriptor(prototype, key);
  const nativeVolume = describe(media, "volume");
  const nativeSetSink = media.setSinkId, nativePlay = media.play;
  const listDevices = navigator.mediaDevices?.enumerateDevices.bind(navigator.mediaDevices);

  const known = new Set();         // WeakRefs to players and mixes
  const seen = new WeakSet();
  const place = new WeakMap();     // "waiting": silent until the extension comes. "there" or "failed".
  const trips = new WeakMap();     // how often it went home, so a move knows when it came too late
  const switching = new WeakMap(); // changes of speaker that Chrome is still at
  const pageSink = new WeakMap();  // the speaker the page itself asked for
  const pageVolume = new WeakMap();
  const mixes = new WeakMap();     // of audio contexts
  const mixed = new WeakMap();     // players that are heard only through an audio context, and its mix
  let isKnown = false, isPatched = false, hasAsked = false;
  let speaker = null;
  let latest = 0;

  function notice(item) {
    if (seen.has(item)) return;
    seen.add(item);
    known.add(new WeakRef(item));
    if (item instanceof Mix) return;
    item.addEventListener("play", () => started(item));
    item.addEventListener("pause", () => {
      if (item.paused) goHome(item);
      mixed.get(item)?.wake();
      mixed.get(item)?.restSoon();
    });
    item.addEventListener("emptied", () => { goHome(item); if (!item.paused) started(item); });
    if (isPatched) remember(item);
  }

  function remember(player) {
    pageSink.set(player, player.sinkId ?? "");
    pageVolume.set(player, nativeVolume.get.call(player));
  }

  const isPlaying = item => item instanceof Mix ? item.context.state === "running" && !item.isResting : !item.paused && !mixed.has(item);

  function setPlace(item, value) {
    if (value) place.set(item, value); else place.delete(item);
    if (item instanceof Mix) item.update(value);
    else nativeVolume.set.call(item, value === "waiting" ? 0 : pageVolume.get(item));
  }

  // Chrome takes a moment for a change of speaker, and until then does nothing for a request to go back
  // to where the player still is. So a request that comes in that time is made once more afterwards.
  function setSink(player, id) {
    const before = switching.get(player), now = nativeSetSink.call(player, id);
    const change = before ? now.catch(() => {}).then(() => before).then(() => nativeSetSink.call(player, id)) : now;
    const end = change.catch(() => {}).then(() => { if (switching.get(player) === end) switching.delete(player); });
    switching.set(player, end);
    return change;
  }

  function goHome(player) {
    if (!place.has(player)) return;
    trips.set(player, (trips.get(player) ?? 0) + 1);
    setPlace(player, "waiting");
    setSink(player, "").catch(() => {});
  }

  // Something started. Only the extension can let it onto its speaker.
  function started(item) {
    if (!(item instanceof Mix)) notice(item);
    if (mixed.has(item)) {
      item = mixed.get(item);
      if (!item) return;
      item.wake();
    }
    if ((isKnown && !speaker) || place.get(item) === "there") return;
    if (speaker) {
      setPlace(item, "waiting");
      // Nobody answers when the extension was switched off. The wrong speaker beats silence.
      setTimeout(() => {
        hasAsked = false;
        if (place.get(item) === "waiting" && isPlaying(item)) setPlace(item, "failed");
      }, 3000);
    }
    if (hasAsked) return;
    hasAsked = true;
    document.dispatchEvent(new CustomEvent("exgota-router-sound"));
  }

  async function move(item, device) {
    if (item instanceof Mix) {
      await item.open(device);
    } else {
      const trip = trips.get(item);
      await setSink(item, device);
      if (trip !== trips.get(item)) return;
    }
    setPlace(item, "there");
  }

  async function send(wanted) {
    const turn = ++latest;
    isKnown = true;
    hasAsked = false;
    document.querySelectorAll("audio, video").forEach(notice);
    if (!isPatched && wanted) patch();
    // `isEarly`: Chrome says that a mix has moved before it has opened the speaker.
    // `isBlind`: whatever plays here was set up before this script came, which cannot reach it.
    const answer = {items: 0, moved: 0, isEarly: false, isBlind: false, errors: []};
    if (!isPatched) return answer;
    const items = [];
    for (const reference of known) {
      const item = reference.deref();
      if (!item || item.context?.state === "closed") known.delete(reference); else items.push(item);
    }

    const isSame = wanted === speaker;
    speaker = wanted;
    if (!speaker) {
      await Promise.all(items.filter(item => place.has(item)).map(async item => {
        if (!(item instanceof Mix)) await setSink(item, pageSink.get(item)).catch(() => {});
        setPlace(item, null);
      }));
      return answer;
    }

    const waiting = items.filter(item => !mixed.has(item) && !(isSame && place.get(item) === "there"));
    const playing = waiting.filter(isPlaying);
    waiting.filter(item => !isPlaying(item)).forEach(item => { place.has(item) && !(item instanceof Mix) ? goHome(item) : setPlace(item, "waiting"); });
    answer.items = items.length;
    answer.moved = items.filter(item => place.get(item) === "there" && !waiting.includes(item)).length;

    let device = "";
    if (playing.length > 0) try {
      const outputs = ((await listDevices?.()) ?? []).filter(output => output.kind === "audiooutput");
      // macOS kept this one waiting, and a newer one has taken over.
      if (turn !== latest) return answer;
      device = outputs.find(({label, deviceId}) => deviceId !== "default" && deviceId !== "communications"
        && (label === speaker || label.startsWith(speaker + " (")))?.deviceId ?? "";
      if (!device) throw new Error(outputs.some(output => output.label) ? "the page does not see this speaker" : "the page sees no speakers");
    } catch (error) {
      // A muted video, as in many ads, is nothing anyone misses.
      if (playing.some(item => !item.muted)) answer.errors.push(String(error));
    }
    await Promise.all(playing.map(async item => {
      try {
        if (!device) return setPlace(item, "failed");
        await move(item, device);
        answer.moved += 1;
        if (item instanceof Mix) answer.isEarly = true;
      } catch (error) {
        // Chrome's way to say that an audio context has this player's sound.
        if (error.name === "AbortError" && !(item instanceof Mix)) {
          mixed.set(item, null);
          return setPlace(item, null);
        }
        setPlace(item, "failed");
        if (!item.muted) answer.errors.push(`${item.constructor.name}: ${error}`);
      }
    }));
    answer.isBlind = isLate && answer.moved === 0 && !items.some(isPlaying);
    return answer;
  }

  // Chrome does not say so when it opened no speaker for a mix, and then nobody hears it. This lets go
  // of every mix that has sound right now, for another try, and tells whether there was one.
  function reopen() {
    let isAny = false;
    for (const reference of known) {
      const mix = reference.deref();
      if (!(mix instanceof Mix) || place.get(mix) !== "there" || !isPlaying(mix) || !mix.hasSound()) continue;
      mix.close();
      setPlace(mix, "waiting");
      isAny = true;
    }
    return isAny;
  }

  // From the first move on, the page keeps seeing its own volume and its own speaker choice (Meet
  // has a menu for that), which come back when the tab is put back.
  function patch() {
    isPatched = true;
    for (const reference of known) {
      const item = reference.deref();
      if (item && !(item instanceof Mix)) remember(item);
    }
    Object.defineProperty(media, "volume", {
      ...nativeVolume,
      get() { return pageVolume.get(this) ?? nativeVolume.get.call(this); },
      set(value) {
        const now = nativeVolume.get.call(this);
        nativeVolume.set.call(this, value); // throws for a value that is out of range
        if (!pageVolume.has(this)) return;
        pageVolume.set(this, Number(value));
        if (place.get(this) === "waiting") nativeVolume.set.call(this, now);
      },
    });
    media.setSinkId = function setSinkId(id) {
      pageSink.set(this, id);
      return speaker ? Promise.resolve() : nativeSetSink.call(this, id);
    };
    // The next track. The change of speaker has to be on its way before the new player is made.
    for (const key of ["src", "srcObject"]) {
      const property = describe(media, key);
      Object.defineProperty(media, key, {...property, set(value) { goHome(this); property.set.call(this, value); }});
    }
    const load = media.load;
    media.load = function () { goHome(this); return load.call(this); };
  }

  media.play = new Proxy(nativePlay, {
    apply(target, player, values) {
      if (player instanceof HTMLMediaElement) started(player);
      return Reflect.apply(target, player, values);
    },
  });
  document.addEventListener("play", event => { if (event.target instanceof HTMLMediaElement) started(event.target); }, true);

  // MARK: Audio contexts

  // Everything a page connects to an audio context's output goes through here.
  class Mix {
    constructor(context) {
      this.context = context;
      this.players = [];             // WeakRefs
      this.isResting = false;
      this.timer = null;
      this.output = context.createGain();
      nativeConnect.call(this.output, context.destination);
      context.addEventListener("statechange", () => {
        if (context.state !== "running") return this.restSoon();
        this.wake();
        started(this);
      });
    }

    async open(device) {
      if (!this.player) {
        this.meter ??= this.context.createAnalyser();
        this.stream = this.context.createMediaStreamDestination();
        this.player = new Audio();
        this.player.srcObject = this.stream.stream;
      }
      await nativeSetSink.call(this.player, device);
      await nativePlay.call(this.player);
      this.restSoon();
    }

    // An open speaker keeps the Mac awake. When the page has paused for as long as it takes Chrome to
    // let go of one, so does this, until the page plays again.
    restSoon() {
      this.timer ??= setTimeout(() => {
        this.timer = null;
        if (place.get(this) !== "there") return;
        this.players = this.players.filter(player => player.deref());
        const isPaused = this.players.length > 0 && this.players.every(player => player.deref()?.paused ?? true) && !this.hasSound();
        if (!isPaused && this.context.state === "running") return;
        this.isResting = true;
        this.close();
        setPlace(this, "waiting");
      }, 20000);
    }

    wake() {
      clearTimeout(this.timer);
      this.timer = null;
      this.isResting = false;
    }

    update(place) {
      nativeDisconnect.call(this.output);
      if (this.meter) nativeConnect.call(this.output, this.meter);
      if (place === "there") nativeConnect.call(this.output, this.stream);
      else if (place !== "waiting") nativeConnect.call(this.output, this.context.destination);
      if (!place) this.close();
    }

    close() {
      if (!this.player) return;
      // Chrome lets go of the speaker right away, and not ten seconds later.
      this.player.srcObject = null;
      this.player = this.stream = null;
    }

    hasSound() {
      const samples = new Float32Array(this.meter.fftSize);
      this.meter.getFloatTimeDomainData(samples);
      return samples.some(sample => Math.abs(sample) > 0.001);
    }
  }

  const nativeConnect = window.AudioNode?.prototype.connect, nativeDisconnect = window.AudioNode?.prototype.disconnect;

  function mixOf(context) {
    let mix = mixes.get(context);
    if (!mix) {
      mix = new Mix(context);
      mixes.set(context, mix);
      notice(mix);
      if (isPlaying(mix)) started(mix);
    }
    return mix;
  }

  const throughMix = node => node instanceof AudioDestinationNode && node.context instanceof AudioContext ? mixOf(node.context).output : node;

  if (nativeConnect) {
    AudioNode.prototype.connect = function connect(target, ...values) {
      const output = throughMix(target);
      const result = nativeConnect.call(this, output, ...values);
      return output === target ? result : target;
    };
    AudioNode.prototype.disconnect = function disconnect(...values) {
      if (values[0] instanceof AudioNode) values[0] = throughMix(values[0]);
      return nativeDisconnect.apply(this, values);
    };
    const createSource = AudioContext.prototype.createMediaElementSource;
    AudioContext.prototype.createMediaElementSource = function createMediaElementSource(player) {
      const source = createSource.call(this, player);
      isMixed(player, this);
      return source;
    };
    window.MediaElementAudioSourceNode = new Proxy(MediaElementAudioSourceNode, {
      construct(target, values, caller) {
        const source = Reflect.construct(target, values, caller);
        isMixed(source.mediaElement, source.context);
        return source;
      },
    });
  }

  function isMixed(player, context) {
    if (place.has(player)) setPlace(player, null);
    notice(player);
    mixed.set(player, mixOf(context));
    mixOf(context).players.push(new WeakRef(player));
  }

  // A tab that was open before the extension may play with something it made earlier and keeps to
  // itself. A player shows up when the page looks where it is.
  const isLate = document.readyState !== "loading";
  if (isLate) {
    const time = describe(media, "currentTime");
    Object.defineProperty(media, "currentTime", {...time, get() {
      if (!seen.has(this) && this instanceof HTMLMediaElement) {
        notice(this);
        if (!this.paused) started(this);
      }
      return time.get.call(this);
    }});
  }

  // MARK: The microphone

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

  Object.defineProperty(window, name, {value: Object.freeze({send, reopen, hold, release})});
})();
