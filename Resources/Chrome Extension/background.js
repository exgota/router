// Tells the Router app which tabs make sound, and puts each tab on the speaker it says.
// The open connection to the app also keeps this worker running.
const APP = "com.exgota.router";
const VERSION = chrome.runtime.getManifest().version;
let port = null;
let sounds = {};             // what the app wants: {tab id: speaker}
let lastReport = "";
let openings = 0;            // how many tabs have the microphone setting open right now
const queues = new Map();    // one change at a time per tab
const icons = new Map();
const reloading = new Set(); // tabs whose old page is no longer of interest
const asking = new Map();    // tabs that wait for the person's answer to macOS, and how often they tried

const session = (async () => {
  const stored = await chrome.storage.session.get(["session", "heard"]);
  const value = {id: stored.session ?? crypto.randomUUID(), heard: new Set(stored.heard)};
  if (!stored.session) await chrome.storage.session.set({session: value.id});
  return value;
})();

// MARK: The app

function connect() {
  if (port) return;
  port = chrome.runtime.connectNative(APP);
  port.onMessage.addListener(async message => {
    if (message.isOpen === true) {
      lastReport = "";
      report();
    } else if (message.isOpen === false) {
      want({});
    } else if (message.sounds) {
      want(message.sounds);
    } else if (message.version && message.version !== VERSION) {
      // An update of the app put a new version of this extension into its folder. Only once, because
      // Chrome may have been given a copy from somewhere else.
      const {startedFor} = await chrome.storage.local.get("startedFor");
      if (startedFor === message.version) return;
      await chrome.storage.local.set({startedFor: message.version});
      chrome.runtime.reload();
    } else if (message.reload) {
      const tab = await tabNumber(message.reload);
      if (!tab) return;
      reloading.add(tab);
      chrome.tabs.reload(tab);
    }
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // the app is not set up, or is gone
    port = null;
    want({});
  });
}

async function want(next) {
  const before = sounds;
  sounds = next;
  for (const id of new Set([...Object.keys(before), ...Object.keys(next)])) {
    if (before[id] === next[id]) continue;
    const tab = await tabNumber(id);
    if (tab) place(tab);
  }
}

// Nil for a tab of another profile, whose own copy of this extension takes care of it.
async function tabNumber(id) {
  const {id: prefix} = await session;
  const [owner, tab] = id.split(":");
  return owner === prefix ? Number(tab) : null;
}

async function icon(url) {
  if (icons.has(url)) return icons.get(url);
  let data = "";
  try {
    const response = await fetch(chrome.runtime.getURL(`/_favicon/?pageUrl=${encodeURIComponent(url)}&size=64`));
    const bytes = new Uint8Array(await response.arrayBuffer());
    data = btoa(String.fromCharCode(...bytes));
  } catch {}
  if (icons.size > 200) icons.clear();
  icons.set(url, data);
  return data;
}

async function report() {
  const {id: prefix, heard} = await session;
  const open = await chrome.tabs.query({});
  const before = heard.size;
  open.filter(tab => tab.audible).forEach(tab => heard.add(tab.id));
  if (heard.size !== before) chrome.storage.session.set({heard: [...heard]});
  const tabs = await Promise.all(open.filter(tab => heard.has(tab.id)).map(async tab => ({
    id: `${prefix}:${tab.id}`,
    title: tab.title || tab.url,
    site: URL.canParse(tab.url) ? new URL(tab.url).hostname.replace(/^www\./, "") : "",
    icon: await icon(tab.url),
    isPlaying: Boolean(tab.audible),
  })));
  const message = JSON.stringify(tabs);
  if (!port || message === lastReport) return;
  lastReport = message;
  port.postMessage({tabs, version: VERSION});
}

// MARK: A tab

// `frame` is the one that has something new to play. Without it the whole tab is placed.
function place(tab, frame) {
  const next = (queues.get(tab) ?? Promise.resolve()).then(() => placeNow(tab, frame));
  queues.set(tab, next);
  next.then(() => { if (queues.get(tab) === next) queues.delete(tab); });
}

const inPage = (target, details) => chrome.scripting.executeScript({target, world: "MAIN", injectImmediately: true, ...details});
const tell = (target, action, ...values) => inPage(target, {
  func: (action, values) => window[Symbol.for("exgota router old")] ? {isOutdated: true}
    : window[Symbol.for("exgota router 2")]?.[action](...values),
  args: [action, values],
});

// A tab that was open before the extension was installed does not have the scripts yet.
async function addScripts(target) {
  await inPage(target, {files: ["page.js"]});
  await inPage(target, {files: ["messenger.js"], world: "ISOLATED"});
}

async function placeNow(tab, frame) {
  if (reloading.has(tab)) return;
  const {id: prefix} = await session;
  const id = `${prefix}:${tab}`;
  const speaker = sounds[id] ?? null;
  const target = frame === undefined ? {tabId: tab, allFrames: true} : {tabId: tab, frameIds: [frame]};
  let answers = [], problem = null, reason = null;
  try {
    if (frame === undefined) await addScripts(target);
    const results = speaker ? await withSpeakers(target, () => send(target, speaker)) : await tell(target, "send", null);
    answers = results.map(({result}) => result).filter(Boolean);
  } catch (error) {
    // Chrome lets no extension into its own pages and its Web Store.
    [reason, problem] = [error === tookTooLong ? "asking" : "page", String(error)];
  }
  // The tab goes to its speaker as soon as the person answers. After two minutes nobody is there.
  const tries = (asking.get(tab) ?? 0) + 1;
  if (speaker && reason === "asking" && tries < 35) {
    if (tries === 1) port?.postMessage({stuck: {id, reason, problem}});
    asking.set(tab, tries);
    setTimeout(place, 500, tab);
    return;
  }
  const hasAsked = asking.delete(tab);
  if (!speaker) return;

  const moved = answers.some(answer => answer.moved > 0);
  const errors = answers.flatMap(answer => answer.errors ?? []).join("; ");
  // One frame is not the whole tab: an ad that stays behind does not matter.
  if (!moved && errors && frame !== undefined) return placeNow(tab);
  if (reason) reason = "page";
  else if (answers.some(answer => answer.isOutdated)) [reason, problem] = ["reload", "has the scripts of an earlier version"];
  else if (!moved && answers.some(answer => answer.isBlind) && (await chrome.tabs.get(tab)).audible) [reason, problem] = ["reload", "plays with something older than the extension"];
  else if (!moved && errors && !answers.some(answer => answer.items > 0 && !answer.errors.length)) [reason, problem] = ["page", errors];
  if (reason) port?.postMessage({stuck: {id, reason, problem}});
  else if (moved || hasAsked) port?.postMessage({moved: id});
  if (!reason && answers.some(answer => answer.isEarly)) setTimeout(listen, 3000, tab, id, speaker);
}

const lost = new Map();      // how often a tab was not heard after a move

// The page says that it moved, but is it heard? Chrome shows that with a delay of two seconds.
async function listen(tab, id, speaker) {
  const {audible} = await chrome.tabs.get(tab).catch(() => ({audible: true}));
  if (audible || sounds[id] !== speaker) return lost.delete(tab);
  const results = await tell({tabId: tab, allFrames: true}, "reopen").catch(() => []);
  if (!results.some(({result}) => result)) return; // it has no sound right now
  const tries = (lost.get(tab) ?? 0) + 1;
  lost.set(tab, tries);
  if (tries < 3) return place(tab);
  lost.delete(tab);
  port?.postMessage({stuck: {id, reason: "reload", problem: "Chrome opened no speaker for it"}});
}

// Chrome 160 needs up to 20 ms to open the speaker of an audio context after it said that it did, also
// on a busy Mac. Without the permission it would stay silent for good.
async function send(target, speaker) {
  const results = await tell(target, "send", speaker);
  if (results.some(({result}) => result?.isEarly)) await new Promise(done => setTimeout(done, 300));
  return results;
}

// Some headsets and displays are a speaker and a microphone in one. The first time Chrome opens one,
// macOS asks about the microphone, and the page hears nothing until there is an answer. The setting
// must not stay open for that long, so the tab tries again and again.
const tookTooLong = new Error("no answer");
const inTime = work => Promise.race([work, new Promise((_, fail) => setTimeout(fail, 3000, tookTooLong))]);

// Chrome only shows a page the other speakers while the page may use the microphone. So that is
// allowed for a moment, and the person's own setting is back right after. The page cannot use the
// microphone in between: page.js makes it wait.
async function withSpeakers(target, work) {
  const {url} = await chrome.tabs.get(target.tabId);
  const {setting} = await chrome.contentSettings.microphone.get({primaryUrl: url});
  if (setting === "allow" && openings === 0) return await inTime(work());
  const {protocol, hostname} = new URL(url);
  await tell(target, "hold");
  openings += 1;
  try {
    await chrome.contentSettings.microphone.set({primaryPattern: `${protocol}//${hostname}:*/*`, setting: "allow"});
    return await inTime(work());
  } finally {
    openings -= 1;
    // Clearing removes only what this extension set. Setting the old value back would override
    // whatever the person chooses for this site later.
    if (openings === 0) await chrome.contentSettings.microphone.clear({});
    await tell(target, "release");
  }
}

// MARK: What Chrome reports

chrome.tabs.onUpdated.addListener(async (tab, change, {url}) => {
  if ("favIconUrl" in change) icons.delete(url);
  if (change.status === "loading") {
    reloading.delete(tab);
    const {id: prefix} = await session;
    if (sounds[`${prefix}:${tab}`]) place(tab);
  }
  if ("audible" in change || "title" in change || "favIconUrl" in change || "url" in change) report();
});
chrome.tabs.onRemoved.addListener(async tab => {
  reloading.delete(tab);
  const {heard} = await session;
  if (heard.delete(tab)) chrome.storage.session.set({heard: [...heard]});
  report();
});
chrome.runtime.onMessage.addListener((message, sender) => {
  if (message !== "sound" || !sender.tab) return;
  session.then(({id: prefix}) => { if (sounds[`${prefix}:${sender.tab.id}`]) place(sender.tab.id, sender.frameId); });
});

chrome.contentSettings.microphone.clear({}); // in case the last run stopped halfway
chrome.alarms.create("connect", {periodInMinutes: 0.5});
chrome.alarms.onAlarm.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(async () => {
  connect();
  // From now on the pages that are open already are watched too, so most of them need no reload.
  // Where an earlier version of this extension was at work, its sound goes back to the Mac's speaker,
  // and only a reload brings the new scripts.
  for (const {id} of await chrome.tabs.query({url: ["http://*/*", "https://*/*"]})) {
    const target = {tabId: id, allFrames: true};
    inPage(target, {func: () => {
      const old = window[Symbol.for("exgota router 2")];
      if (!old) return;
      old.send(null);
      window[Symbol.for("exgota router old")] = true;
    }}).then(() => addScripts(target)).catch(() => {});
  }
});
connect();
