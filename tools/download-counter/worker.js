// Quantum Dock 2 download counter: a Cloudflare Worker.
//
// Buy Me a Coffee sends a webhook for every shop (Extra) order. This Worker checks
// the signature, counts orders of the Quantum Dock 2 Extra once each, and serves
// the total as a shields.io badge for the README.
//
//   POST /webhook  Buy Me a Coffee webhook (extra_purchase.created / .refunded)
//   GET  /badge    shields.io endpoint JSON  -> https://img.shields.io/endpoint?url=<worker>/badge
//   GET  /count    the plain number
//
// Settings (Cloudflare dashboard > the Worker > Settings):
//   COUNTS       KV namespace binding (required)
//   BMC_SECRET   secret: the webhook's Signing secret from Buy Me a Coffee (required)
//   START_COUNT  variable: downloads made before the webhook existed (optional, default 0)
//   EXTRA_ID     variable: the Extra's id (optional; default 612849)
//   EXTRA_TITLE  variable: or match the Extra by a title containing this (default "Quantum Dock 2")

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "POST" && url.pathname === "/webhook") return webhook(request, env);
    if (request.method === "GET" && url.pathname === "/badge") return badge(env);
    if (request.method === "GET" && url.pathname === "/count") return text(String(await total(env)));
    return text("Not found", 404);
  },
};

async function webhook(request, env) {
  const raw = await request.text();
  const signature = request.headers.get("x-signature-sha256") || "";
  if (!env.BMC_SECRET || !(await validSignature(raw, env.BMC_SECRET, signature))) return text("Bad signature", 401);

  let event;
  try { event = JSON.parse(raw); } catch { return text("Bad JSON", 400); }
  const data = event.data || {};
  // Test events from the dashboard are accepted but never counted.
  if (!event.live_mode) return text("Test event received");
  if (!String(event.type || "").startsWith("extra_purchase.")) return text("Ignored");

  const qty = ours(data.extras, env);
  if (!qty || data.id == null) return text("Not this Extra");

  // One KV key per order, so retried deliveries are counted once.
  const key = `order:${data.id}`;
  const seen = await env.COUNTS.get(key);
  const refunded = event.type === "extra_purchase.refunded" || data.status === "refunded" || data.refunded === "true";
  let delta = 0;
  if (refunded) {
    if (seen === "counted") { delta = -qty; await env.COUNTS.put(key, "refunded"); }
    else if (!seen) await env.COUNTS.put(key, "refunded");
  } else if (!seen) {
    delta = qty; await env.COUNTS.put(key, "counted");
  }
  if (delta) {
    const n = parseInt((await env.COUNTS.get("total")) || "0", 10) + delta;
    await env.COUNTS.put("total", String(Math.max(0, n)));
  }
  return text(delta ? `Counted ${delta}` : "Already handled");
}

// Quantity of the Quantum Dock 2 Extra in this order (0 if it isn't in it).
function ours(extras, env) {
  const id = String(env.EXTRA_ID || "612849");
  const title = String(env.EXTRA_TITLE ?? "Quantum Dock 2").toLowerCase();
  let qty = 0;
  for (const e of extras || []) {
    if (String(e.id) === id || (title && String(e.title || "").toLowerCase().includes(title))) {
      qty += Math.max(1, parseInt(e.quantity || 1, 10));
    }
  }
  return qty;
}

async function total(env) {
  const counted = parseInt((await env.COUNTS.get("total")) || "0", 10);
  return counted + parseInt(env.START_COUNT || "0", 10);
}

async function badge(env) {
  const body = {
    schemaVersion: 1,
    label: "downloads",
    message: short(await total(env)),
    color: "7C5CFF",
    namedLogo: "buymeacoffee",
    logoColor: "white",
    cacheSeconds: 3600,
  };
  return new Response(JSON.stringify(body), {
    headers: { "content-type": "application/json", "cache-control": "public, max-age=600", "access-control-allow-origin": "*" },
  });
}

function short(n) {
  const f = (v, s) => `${v.toFixed(1).replace(/\.0$/, "")}${s}`;
  if (n >= 1e6) return f(n / 1e6, "M");
  if (n >= 1e3) return f(n / 1e3, "k");
  return String(n);
}

async function validSignature(raw, secret, signature) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw)));
  const expected = [...mac].map((b) => b.toString(16).padStart(2, "0")).join("");
  const given = signature.trim().toLowerCase();
  if (given.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ given.charCodeAt(i);
  return diff === 0;
}

function text(body, status = 200) {
  return new Response(body, { status, headers: { "content-type": "text/plain" } });
}
