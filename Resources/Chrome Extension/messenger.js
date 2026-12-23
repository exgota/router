// The page's own code cannot talk to the extension; this passes on "something started playing".
if (!self.isRouterListening) {
  self.isRouterListening = true;
  document.addEventListener("exgota-router-sound", () => {
    chrome.runtime?.sendMessage("sound").catch(() => {});
  });
}
