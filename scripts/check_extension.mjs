// Checks the Chrome extension on the MacBook: a test Chrome loads it, and this script stands in for
// the app at the other end of the relay. Needs playwright; see the README. Silent. Takes a minute and a
// half, because Chrome checks a player's speaker again only when it was quiet for 15 seconds.
import { chromium } from "playwright";
import { globSync, readFileSync, mkdirSync, writeFileSync, rmSync, existsSync, unlinkSync } from "node:fs";
import { execFileSync } from "node:child_process";
import net from "node:net"; import os from "node:os"; import path from "node:path";
import http from "node:http";
const root = import.meta.dirname, app = root + "/Router.app/Contents";
const profile = path.join(root, "profile_check");
rmSync(profile, {recursive: true, force: true}); mkdirSync(profile + "/NativeMessagingHosts", {recursive: true});
writeFileSync(profile + "/NativeMessagingHosts/com.exgota.router.json", JSON.stringify({name: "com.exgota.router",
  description: "test", type: "stdio", path: app + "/MacOS/Router", allowed_origins: ["chrome-extension://bppinpfiachgiipndkollpcmpoefigml/"]}));
const socketFolder = os.homedir() + "/Library/Application Support/Router"; mkdirSync(socketFolder, {recursive: true});
const socketPath = socketFolder + "/browser.socket"; if (existsSync(socketPath)) unlinkSync(socketPath);
let client, tabs = [], hello, hellos = 0, version, stuck = [], buffer = Buffer.alloc(0);
const server = net.createServer(connection => { client = connection; buffer = Buffer.alloc(0);
  connection.on("data", chunk => { buffer = Buffer.concat([buffer, chunk]);
    while (buffer.length >= 4 && buffer.length >= 4 + buffer.readUInt32LE()) { const size = buffer.readUInt32LE();
      const message = JSON.parse(buffer.subarray(4, 4 + size)); buffer = buffer.subarray(4 + size);
      if (message.browser !== undefined) { hello = message.browser; hellos += 1; } if (message.tabs) { tabs = message.tabs; version = message.version; } if (message.stuck) stuck.push(message.stuck); } }); });
await new Promise(done => server.listen(socketPath, done));
const say = message => { const body = Buffer.from(JSON.stringify(message)), head = Buffer.alloc(4); head.writeUInt32LE(body.length); client.write(Buffer.concat([head, body])); };
const order = sounds => say({sounds});
const tone = () => { const rate = 48000, data = Buffer.alloc(44 + rate * 2); data.write("RIFF", 0); data.writeUInt32LE(36 + rate * 2, 4);
  data.write("WAVEfmt ", 8); data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22); data.writeUInt32LE(rate, 24);
  data.writeUInt32LE(rate * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34); data.write("data", 36); data.writeUInt32LE(rate * 2, 40);
  for (let i = 0; i < rate; i += 1) data.writeInt16LE(6000 * Math.sin(2 * Math.PI * 440 * i / rate), 44 + i * 2); return data; };
const graph = 'const context = new AudioContext(), level = context.createGain(); level.gain.value = .1; level.connect(context.destination);';
const files = {"/tone.wav": tone(), "/next.wav": tone(),
  "/one.html": '<title>one</title><audio src="tone.wav" loop autoplay></audio>', "/two.html": '<title>two</title><audio src="tone.wav" loop autoplay></audio>',
  "/late.html": '<title>late</title><script>window.start = () => { window.player = new Audio("tone.wav"); player.loop = true; player.play(); }</script>',
  "/graph.html": `<title>graph</title><script>${graph} const tone = context.createOscillator(); tone.connect(level); tone.start();</script>`,
  // SoundCloud plays like this.
  "/mixed.html": `<title>mixed</title><script>${graph} const player = new Audio("tone.wav"); player.loop = true; context.createMediaElementSource(player).connect(level); player.play();</script>`};
const pageServer = http.createServer((request, response) => { const [file, delay] = request.url.split("?"), body = files[file]; response.writeHead(body ? 200 : 404,
  {"content-type": file.endsWith("wav") ? "audio/wav" : "text/html"}); setTimeout(() => response.end(body), Number(delay ?? 0)); });
await new Promise(done => pageServer.listen(0, "127.0.0.1", done));
const site = `http://localhost:${pageServer.address().port}`;
const browser = globSync(os.homedir() + "/Library/Caches/ms-playwright/chromium-*/*/*.app/Contents/MacOS/*").sort().at(-1);
const context = await chromium.launchPersistentContext(profile, {headless: false, executablePath: browser,
  ignoreDefaultArgs: ["--mute-audio", "--disable-extensions"], args: [`--load-extension=${app}/Resources/Chrome Extension`,
  `--disable-extensions-except=${app}/Resources/Chrome Extension`, "--autoplay-policy=no-user-gesture-required", "--window-size=600,400"]});
const wait = ms => new Promise(done => setTimeout(done, ms));
let failures = 0;
const check = (name, ok, extra = "") => { failures += ok ? 0 : 1; console.log((ok ? "PASS  " : "FAIL  ") + name, extra); };
const playing = () => execFileSync(root + "/audio_route_check", ["playing"]).toString().split("\n").filter(line => /chrome/i.test(line)).join("; ");
const until = async (test, ms = 6000) => { for (const end = Date.now() + ms; Date.now() < end; await wait(100)) if (await test()) return true; return false; };
const speaker = "BlackHole 2ch";
// What macOS says, and not what the page thinks.
const isThere = () => playing().includes(speaker);
const arrives = () => until(isThere), leaves = () => until(() => !isThere());
try {
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent("serviceworker");
  check("extension starts the relay, which finds the app", await until(() => hello !== undefined), hello);
  // Without it Chrome does not start an extension from a folder a second time.
  const settings = await context.newPage(); await settings.goto("chrome://extensions");
  await settings.evaluate(() => chrome.developerPrivate.updateProfileConfiguration({inDeveloperMode: true})); await settings.close();
  const pages = {};
  for (const name of ["one", "two", "late", "graph", "mixed"]) { pages[name] = await context.newPage(); await pages[name].goto(`${site}/${name}.html`); }
  const id = title => tabs.find(tab => tab.title === title)?.id;
  check("tabs that play are reported", await until(() => id("one") && id("two") && id("graph") && id("mixed")), tabs.map(t => t.title + ":" + t.isPlaying).join(" "));
  check("with the extension's version", version === JSON.parse(readFileSync(app + "/Resources/Chrome Extension/manifest.json")).version, version);
  const sink = name => pages[name].evaluate(() => (window.player ?? document.querySelector("audio")).sinkId);
  const microphone = () => worker.evaluate(async url => (await chrome.contentSettings.microphone.get({primaryUrl: url})).setting, site + "/");
  const before = await microphone();

  order({[id("one")]: speaker});
  check("a tab moves", await arrives(), playing());
  check("the other tab does not", await sink("two") === "");
  check("microphone setting is back", await until(async () => await microphone() === before), before);
  check("the page may not list speakers now", await pages.one.evaluate(async () => (await navigator.mediaDevices.enumerateDevices()).every(d => !d.label)));
  const kept = [];
  for (const delay of [0, 0, 50, 50, 300, 300]) {
    await pages.one.evaluate(delay => { const player = document.querySelector("audio"); player.src = "next.wav?" + delay; player.play(); }, delay);
    await wait(1200 + delay);
    kept.push(isThere());
  }
  check("six next tracks stay there, however long they load", kept.every(Boolean), kept.join(" "));
  await pages.one.evaluate(() => document.querySelector("audio").pause());
  check("a pause is silent", await until(() => !isThere(), 18000));
  await wait(17000);
  await pages.one.evaluate(() => document.querySelector("audio").play());
  check("and so does the sound after a long pause", await arrives(), playing());
  await pages.one.reload();
  await wait(1500);
  check("and after a reload", await arrives(), playing());

  for (const [name, what, pause, play] of [["graph", "a page that makes its own sound", () => context.suspend(), () => context.resume()],
    ["mixed", "a player inside such a page", () => player.pause(), () => player.play()]]) {
    order({});
    check("back on the Mac", await leaves(), playing());
    order({[id(name)]: speaker});
    check(what + " moves", await arrives(), playing());
    await wait(1500);
    check("and stays", isThere(), playing());
    await pages[name].evaluate(pause);
    check("a pause frees the speaker", await until(() => !isThere(), 30000), playing());
    await wait(name === "graph" ? 17000 : 0);
    await pages[name].evaluate(play);
    check("which has the sound again afterwards", await arrives(), playing());
  }
  await pages.mixed.evaluate(() => { player.src = "next.wav"; player.play(); });
  await wait(1500);
  check("and with the next track", isThere(), playing());

  await pages.late.evaluate(() => { document.title = "late"; window.start(); });
  await until(() => id("late"));
  order({[id("late")]: speaker});
  await until(async () => await sink("late") !== "");
  await pages.late.evaluate(() => { window.player.pause(); window.start(); });
  check("a player made later moves too", await until(async () => await sink("late") !== ""));
  check("nothing got stuck so far", stuck.length === 0, JSON.stringify(stuck));
  order({[id("one")]: speaker, [id("two")]: "No Such Speaker"});
  check("a tab that cannot move says why", await until(() => stuck.length > 0) && stuck[0].id === id("two") && stuck[0].reason === "page", JSON.stringify(stuck));
  check("and it still plays", await until(async () => await pages.two.evaluate(() => { const player = document.querySelector("audio"); return !player.paused && !player.muted && player.sinkId === ""; })));
  await pages.two.evaluate(() => { window.isOld = true; });
  const problems = stuck.length;
  say({reload: id("two")});
  order({[id("one")]: speaker, [id("two")]: speaker});
  check("the app can reload a tab, which then moves", await until(async () => await pages.two.evaluate(() => !window.isOld && document.querySelector("audio").sinkId !== "").catch(() => false)));
  check("without asking the old page once more", stuck.length === problems, JSON.stringify(stuck.slice(problems)));
  check("the first tab stayed all the while", isThere(), playing());
  const greeted = hellos;
  say({version: "0"});
  check("an update of the app restarts the extension", await until(() => hellos > greeted));
  await wait(1000);
  say({version: "0"});
  await wait(2000);
  check("but only once", hellos === greeted + 1, hellos - greeted);
  check("sound of the old scripts goes back to the Mac", await leaves(), playing());
  const said = stuck.length;
  await until(() => id("one"));
  order({[id("one")]: speaker});
  check("an open tab asks to be reloaded", await until(() => stuck.length > said) && stuck.at(-1).reason === "reload", JSON.stringify(stuck.slice(said)));
  say({reload: id("one")});
  check("and then moves", await arrives(), playing());
  client.destroy(); server.close();
  check("app gone: the tab is back", await leaves(), playing());
} catch (error) { check(error.message.split("\n")[0], false); }
await context.close(); server.close(); if (existsSync(socketPath)) unlinkSync(socketPath);
rmSync(profile, {recursive: true, force: true}); process.exit(failures ? 1 : 0);
