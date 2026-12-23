// Checks the Chrome extension on the MacBook: a test Chrome loads it, and this script stands in for
// the app at the other end of the relay. Needs playwright; see the README. Silent.
import { chromium } from "playwright";
import { globSync, mkdirSync, writeFileSync, rmSync, existsSync, unlinkSync } from "node:fs";
import { execFileSync } from "node:child_process";
import net from "node:net"; import os from "node:os"; import path from "node:path";
import http from "node:http";
const root = import.meta.dirname, app = root + "/Speaker Router.app/Contents";
const profile = path.join(root, "profile_check");
rmSync(profile, {recursive: true, force: true}); mkdirSync(profile + "/NativeMessagingHosts", {recursive: true});
writeFileSync(profile + "/NativeMessagingHosts/com.exgota.speaker_router.json", JSON.stringify({name: "com.exgota.speaker_router",
  description: "test", type: "stdio", path: app + "/MacOS/SpeakerRouter", allowed_origins: ["chrome-extension://bppinpfiachgiipndkollpcmpoefigml/"]}));
const socketFolder = os.homedir() + "/Library/Application Support/Speaker Router"; mkdirSync(socketFolder, {recursive: true});
const socketPath = socketFolder + "/browser.socket"; if (existsSync(socketPath)) unlinkSync(socketPath);
let client, tabs = [], hello, stuck = [], buffer = Buffer.alloc(0);
const server = net.createServer(connection => { client = connection; buffer = Buffer.alloc(0);
  connection.on("data", chunk => { buffer = Buffer.concat([buffer, chunk]);
    while (buffer.length >= 4 && buffer.length >= 4 + buffer.readUInt32LE()) { const size = buffer.readUInt32LE();
      const message = JSON.parse(buffer.subarray(4, 4 + size)); buffer = buffer.subarray(4 + size);
      if (message.browser !== undefined) hello = message.browser; if (message.tabs) tabs = message.tabs; if (message.stuck) stuck.push(message.stuck.id); } }); });
await new Promise(done => server.listen(socketPath, done));
const order = sounds => { const body = Buffer.from(JSON.stringify({sounds})), head = Buffer.alloc(4); head.writeUInt32LE(body.length); client.write(Buffer.concat([head, body])); };
const tone = () => { const rate = 48000, data = Buffer.alloc(44 + rate * 2); data.write("RIFF", 0); data.writeUInt32LE(36 + rate * 2, 4);
  data.write("WAVEfmt ", 8); data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22); data.writeUInt32LE(rate, 24);
  data.writeUInt32LE(rate * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34); data.write("data", 36); data.writeUInt32LE(rate * 2, 40);
  for (let i = 0; i < rate; i += 1) data.writeInt16LE(6000 * Math.sin(2 * Math.PI * 440 * i / rate), 44 + i * 2); return data; };
const files = {"/tone.wav": tone(),
  "/one.html": '<title>one</title><audio src="tone.wav" loop autoplay></audio>', "/two.html": '<title>two</title><audio src="tone.wav" loop autoplay></audio>',
  "/late.html": '<title>late</title><script>window.start = () => { window.player = new Audio("tone.wav"); player.loop = true; player.play(); }</script>',
  "/graph.html": '<title>graph</title><script>const context = window.player = new AudioContext(), tone = context.createOscillator(), level = context.createGain(); level.gain.value = .1; tone.connect(level).connect(context.destination); tone.start();</script>'};
const pageServer = http.createServer((request, response) => { const body = files[request.url]; response.writeHead(body ? 200 : 404,
  {"content-type": request.url.endsWith("wav") ? "audio/wav" : "text/html"}); response.end(body); });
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
try {
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent("serviceworker");
  check("extension starts the relay, which finds the app", await until(() => hello !== undefined), hello);
  const pages = {};
  for (const name of ["one", "two", "late", "graph"]) { pages[name] = await context.newPage(); await pages[name].goto(`${site}/${name}.html`); }
  const id = title => tabs.find(tab => tab.title === title)?.id;
  check("tabs that play are reported", await until(() => id("one") && id("two") && id("graph")), tabs.map(t => t.title + ":" + t.isPlaying).join(" "));
  const sink = name => pages[name].evaluate(() => (window.player ?? document.querySelector("audio")).sinkId);
  const microphone = () => worker.evaluate(async url => (await chrome.contentSettings.microphone.get({primaryUrl: url})).setting, site + "/");
  const before = await microphone(), speaker = "BlackHole 2ch";
  order({[id("one")]: {speaker, gain: 1}});
  check("a tab moves", await until(async () => await sink("one") !== ""), playing());
  check("the other tab does not", await sink("two") === "");
  check("microphone setting is back", await until(async () => await microphone() === before), before);
  check("the page may not list speakers now", await pages.one.evaluate(async () => (await navigator.mediaDevices.enumerateDevices()).every(d => !d.label)));
  await pages.one.evaluate(() => { document.querySelector("audio").volume = 0.5; });
  order({[id("one")]: {speaker, gain: 0.25}});
  await wait(400);
  check("the page still sees its own volume", await pages.one.evaluate(() => document.querySelector("audio").volume) === 0.5);
  await pages.one.reload();
  check("a reload stays on its speaker", await until(async () => await sink("one") !== ""));
  order({[id("one")]: {speaker, gain: 1}, [id("graph")]: {speaker, gain: 1}});
  check("a page that makes its own sound moves", await until(async () => await sink("graph") !== ""));
  await pages.late.evaluate(() => { document.title = "late"; window.start(); });
  await until(() => id("late"));
  order({[id("late")]: {speaker, gain: 1}});
  await until(async () => await sink("late") !== "");
  const second = await pages.late.evaluate(async () => { window.player.pause(); window.start(); await new Promise(r => setTimeout(r, 900)); return window.player.sinkId; });
  check("a player made later moves too", second !== "");
  order({[id("two")]: {speaker: "No Such Speaker", gain: 1}});
  check("a tab that cannot move says so", await until(() => stuck.length > 0));
  check("and the others are back", await until(async () => await sink("one") === "" && await sink("graph") === ""));
  order({[id("one")]: {speaker, gain: 1}});
  await until(async () => await sink("one") !== "");
  client.destroy(); server.close();
  check("app gone: the tab is back", await until(async () => await sink("one") === ""));
} catch (error) { check(error.message.split("\n")[0], false); }
await context.close(); server.close(); if (existsSync(socketPath)) unlinkSync(socketPath);
rmSync(profile, {recursive: true, force: true}); process.exit(failures ? 1 : 0);
