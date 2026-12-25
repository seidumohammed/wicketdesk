// Runs beside the page as a worker and does nothing but tick. Browsers slow
// the timers of a page in a background tab to one a minute, but not these.
setInterval(() => postMessage(true), 10_000)
