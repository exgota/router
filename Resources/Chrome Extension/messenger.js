// The page's own code cannot talk to the extension; this passes on "something started playing".
// When the extension starts again, the page still has the old listener, which reaches nobody.
document.removeEventListener("exgota-router-sound", self.routerListener);
self.routerListener = () => { chrome.runtime?.sendMessage("sound").catch(() => {}); };
document.addEventListener("exgota-router-sound", self.routerListener);
