// GET /chorus/success: one self-contained page, no external assets. It polls
// /chorus/license, then hands the token to the app and shows it to copy by hand.

const STYLE = `
  :root { color-scheme: light dark; }
  body { font: 16px/1.5 -apple-system, system-ui, sans-serif; max-width: 34rem; margin: 15vh auto 0; padding: 0 1.25rem; }
  h1 { font-size: 1.4rem; margin: 0 0 .5rem; }
  p { margin: .5rem 0; }
  textarea { width: 100%; box-sizing: border-box; height: 7rem; font: 12px/1.4 ui-monospace, monospace; margin-top: .75rem; }
  a.button, button { display: inline-block; font: inherit; padding: .45rem 1rem; margin: .5rem .5rem 0 0; border-radius: 8px; border: 1px solid #b4532f; background: #b4532f; color: #fff; text-decoration: none; cursor: pointer; }
  button.plain { background: transparent; color: inherit; border-color: currentColor; }
  [hidden] { display: none; }
`;

const SCRIPT = `
(function () {
  var id = __CHECKOUT_ID__;
  var SCHEME = __SCHEME__;
  var POLL_MS = 2000;
  var LIMIT_MS = 60000;
  var REQUEST_MS = 8000;
  // A fallback poll can make the Worker call Polar twice, 8 s each.
  var FALLBACK_REQUEST_MS = 18000;
  var FALLBACK_AFTER_MS = 20000;
  var started = Date.now();
  var polls = 0;
  var finished = false;
  var el = function (name) { return document.getElementById(name); };

  function finish() {
    finished = true;
    clearTimeout(deadline);
  }

  function done(token) {
    if (finished) return;
    finish();
    el("waiting").hidden = true;
    el("ready").hidden = false;
    el("token").value = token;
    el("open").href = SCHEME + "://activate?license=" + encodeURIComponent(token);
    window.location = el("open").href;
  }

  function timedOut() {
    if (finished) return;
    finish();
    el("waiting").hidden = true;
    el("late").hidden = false;
  }

  function copy() {
    var box = el("token");
    box.select();
    var text = box.value;
    var finishCopy = function () { el("copy").textContent = "Copied"; };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(finishCopy, function () { document.execCommand("copy"); finishCopy(); });
    } else {
      document.execCommand("copy");
      finishCopy();
    }
  }

  function next() {
    if (!finished) setTimeout(poll, POLL_MS);
  }

  function poll() {
    if (finished) return;
    polls += 1;
    var elapsed = Date.now() - started;
    // After the webhook window, every fifth poll (about every 10 s) lets the Worker ask Polar.
    var fallback = elapsed >= FALLBACK_AFTER_MS && polls % 5 === 0 ? "&fallback=1" : "";
    var controller = new AbortController();
    var cutOff = setTimeout(function () { controller.abort(); }, fallback ? FALLBACK_REQUEST_MS : REQUEST_MS);
    fetch("/chorus/license?checkout_id=" + encodeURIComponent(id) + fallback, { cache: "no-store", signal: controller.signal })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (body) {
        clearTimeout(cutOff);
        if (body && typeof body.license === "string") { done(body.license); return; }
        next();
      })
      .catch(function () { clearTimeout(cutOff); next(); });
  }

  // A separate timer ends the wait, so a poll that hangs cannot hold the page here.
  var deadline = setTimeout(timedOut, LIMIT_MS);
  el("copy").addEventListener("click", copy);
  poll();
})();
`;

// Inline JSON in a script block: neutralize anything that could close it.
function scriptString(value) {
  return JSON.stringify(value)
    .replaceAll("<", "\\u003c")
    .replaceAll(">", "\\u003e")
    .replaceAll("&", "\\u0026")
    .replaceAll(" ", "\\u2028")
    .replaceAll(" ", "\\u2029");
}

export function successPageScript(checkoutId, scheme) {
  return SCRIPT.replace("__CHECKOUT_ID__", () => scriptString(checkoutId)).replace("__SCHEME__", () => scriptString(scheme));
}

export function successPage(checkoutId, scheme) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Chorus Plus</title>
<style>${STYLE}</style>
</head>
<body>
<main>
<section id="waiting">
<h1>Getting your license</h1>
<p>Your payment went through. This page picks up your license in a few seconds.</p>
</section>
<section id="ready" hidden>
<h1>Your license is ready</h1>
<p>Chorus should open and add it. If it does not, use the button, or copy the license below and paste it into the Chorus Plus pane of Chorus Settings.</p>
<a id="open" class="button" href="#">Open Chorus</a>
<button id="copy" type="button" class="plain">Copy license</button>
<textarea id="token" readonly spellcheck="false" aria-label="License"></textarea>
</section>
<section id="late" hidden>
<h1>Your license has not arrived yet</h1>
<p>Check the receipt email from Polar. It holds a license key. In the Chorus Plus pane of Chorus Settings, paste the key and click Restore.</p>
</section>
</main>
<script>${successPageScript(checkoutId, scheme)}</script>
</body>
</html>
`;
}
