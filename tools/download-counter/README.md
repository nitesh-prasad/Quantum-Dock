# Download counter

`worker.js` is a Cloudflare Worker that counts Quantum Dock 2 downloads from Buy Me a Coffee webhooks and serves them as a badge.

## Set up

1. **Cloudflare** (free account): *Workers & Pages › Create › Create Worker*, name it `quantum-dock-downloads`, *Deploy*, then *Edit code*, replace everything with `worker.js`, and *Deploy*.
2. **KV storage:** *Storage & Databases › KV › Create* a namespace called `quantum-dock-downloads`. In the Worker, *Settings › Bindings › Add › KV namespace*: variable name `COUNTS`, that namespace.
3. **Buy Me a Coffee:** *Integrations › Webhooks › Create webhook*. Endpoint URL: `https://quantum-dock-downloads.<your-subdomain>.workers.dev/webhook`. Events: `extra_purchase.created` and `extra_purchase.refunded`. Save, then copy the **Signing secret**.
4. **Back in the Worker:** *Settings › Variables and Secrets*:
   - `BMC_SECRET` (type **Secret**): the signing secret.
   - `START_COUNT` (type Text, optional): downloads made before the webhook was set up, from your Buy Me a Coffee dashboard.
5. Check `https://quantum-dock-downloads.<your-subdomain>.workers.dev/count` shows the number.

The README badge is:

```
https://img.shields.io/endpoint?url=https://quantum-dock-downloads.<your-subdomain>.workers.dev/badge
```

Dashboard test events are accepted but not counted. Each order is counted once, even if Buy Me a Coffee retries the delivery, and refunds are subtracted.
