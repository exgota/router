// The page's own code cannot talk to the extension; this passes on "something started playing".
if (!self.isSpeakerRouterListening) {
  self.isSpeakerRouterListening = true;
  document.addEventListener("speaker-router-sound", () => {
    chrome.runtime?.sendMessage("sound").catch(() => {});
  });
}
