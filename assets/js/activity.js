// Lets the demo page know that someone is still using one of its frames. Only
// demo pages do this. See DemoStage in app.js.

const NAME = "wicketdesk-activity"

export function reportActivity() {
  const channel = new BroadcastChannel(NAME)
  let told = 0
  const tell = () => {
    if(Date.now() - told < 1000) return
    told = Date.now()
    channel.postMessage(true)
  }
  for(const type of ["pointerdown", "keydown"]) {
    window.addEventListener(type, tell, {capture: true, passive: true})
  }
}

export function onActivity(callback) {
  const channel = new BroadcastChannel(NAME)
  channel.onmessage = callback
  return () => channel.close()
}
