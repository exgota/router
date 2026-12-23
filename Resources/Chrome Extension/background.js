// Tells the Router app which tabs make sound, and puts each tab on the speaker it says.
// The open connection to the app also keeps this worker running.
const APP = "com.exgota.router";
let port = null;
let sounds = {};            // what the app wants: {tab id: {speaker, gain}}
let lastReport = "";
let openings = 0;           // how many tabs have the microphone setting open right now
const queues = new Map();   // one change at a time per tab
const icons = new Map();
const asking = new Map();   // tabs that wait for the person's answer to macOS, and how often they tried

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
    }
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // the app is not set up, or is gone
    port = null;
    want({});
  });
}

async function want(next) {
  const {id: prefix} = await session;
  const before = sounds;
  sounds = next;
  for (const id of new Set([...Object.keys(before), ...Object.keys(next)])) {
    if (JSON.stringify(before[id]) === JSON.stringify(next[id])) continue;
    const [owner, tab] = id.split(":");
    if (owner === prefix) place(Number(tab));
  }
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
  port.postMessage({tabs});
}

// MARK: A tab

function place(tab) {
  const next = (queues.get(tab) ?? Promise.resolve()).then(() => placeNow(tab));
  queues.set(tab, next);
  next.then(() => { if (queues.get(tab) === next) queues.delete(tab); });
}

const everyFrame = (tab, details) => chrome.scripting.executeScript({
  target: {tabId: tab, allFrames: true}, world: "MAIN", injectImmediately: true, ...details,
});
const tell = (tab, action, ...values) => everyFrame(tab, {
  func: (action, values) => window[Symbol.for("exgota router")]?.[action](...values), args: [action, values],
});

async function placeNow(tab) {
  const {id: prefix} = await session;
  const id = `${prefix}:${tab}`;
  const {speaker, gain} = sounds[id] ?? {speaker: null, gain: 1};
  let stuck = null, moved = 0;
  try {
    // A tab that was open before the extension was installed does not have the scripts yet.
    await everyFrame(tab, {files: ["page.js"]});
    await everyFrame(tab, {files: ["messenger.js"], world: "ISOLATED"});
    const results = speaker ? await withSpeakers(tab, () => tell(tab, "send", speaker, gain))
                            : await tell(tab, "send", null, gain);
    const total = key => results.reduce((sum, {result}) => sum + (result?.[key] ?? 0), 0);
    moved = total("moved");
    if (total("items") > 0 && moved === 0) stuck = "page";
  } catch (error) {
    // Chrome lets no extension into its own pages and its Web Store.
    stuck = error === tookTooLong ? "asking" : "page";
  }
  // The tab goes to its speaker as soon as the person answers. After two minutes nobody is there.
  const tries = (asking.get(tab) ?? 0) + 1;
  if (speaker && stuck === "asking" && tries < 35) {
    if (tries === 1) port?.postMessage({stuck: {id, reason: stuck}});
    asking.set(tab, tries);
    setTimeout(place, 500, tab);
    return;
  }
  const hasAsked = asking.delete(tab);
  if (speaker && stuck) port?.postMessage({stuck: {id, reason: "page"}});
  else if (speaker && (moved > 0 || hasAsked)) port?.postMessage({moved: id});
}

// Some headsets and displays are a speaker and a microphone in one. The first time Chrome opens one,
// macOS asks about the microphone, and the page hears nothing until there is an answer. The setting
// must not stay open for that long, so the tab tries again and again.
const tookTooLong = new Error("no answer");
const inTime = work => Promise.race([work, new Promise((_, fail) => setTimeout(fail, 3000, tookTooLong))]);

// Chrome only shows a page the other speakers while the page may use the microphone. So that is
// allowed for a moment, and the person's own setting is back right after. The page cannot use the
// microphone in between: page.js makes it wait.
async function withSpeakers(tab, work) {
  const {url} = await chrome.tabs.get(tab);
  const {setting} = await chrome.contentSettings.microphone.get({primaryUrl: url});
  if (setting === "allow" && openings === 0) return await inTime(work());
  const {protocol, hostname} = new URL(url);
  await tell(tab, "hold");
  openings += 1;
  try {
    await chrome.contentSettings.microphone.set({primaryPattern: `${protocol}//${hostname}:*/*`, setting: "allow"});
    return await inTime(work());
  } finally {
    openings -= 1;
    // Clearing removes only what this extension set. Setting the old value back would override
    // whatever the person chooses for this site later.
    if (openings === 0) await chrome.contentSettings.microphone.clear({});
    await tell(tab, "release");
  }
}

// MARK: What Chrome reports

chrome.tabs.onUpdated.addListener(async (tab, change, {url}) => {
  if ("favIconUrl" in change) icons.delete(url);
  if (change.status === "loading") {
    const {id: prefix} = await session;
    if (sounds[`${prefix}:${tab}`]) place(tab);
  }
  if ("audible" in change || "title" in change || "favIconUrl" in change || "url" in change) report();
});
chrome.tabs.onRemoved.addListener(async tab => {
  const {heard} = await session;
  if (heard.delete(tab)) chrome.storage.session.set({heard: [...heard]});
  report();
});
chrome.runtime.onMessage.addListener((message, sender) => {
  if (message !== "sound" || !sender.tab) return;
  session.then(({id: prefix}) => { if (sounds[`${prefix}:${sender.tab.id}`]) place(sender.tab.id); });
});

chrome.contentSettings.microphone.clear({}); // in case the last run stopped halfway
chrome.alarms.create("connect", {periodInMinutes: 0.5});
chrome.alarms.onAlarm.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
