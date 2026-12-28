// Control LLM "Report this answer" worker.
// Keeps the page out of search engines, drops bot submissions (hidden field,
// too-fast submits, oversized bodies), rate-limits per visitor and per day,
// and sends what's left to REPORT_TO.

const NOINDEX = "noindex, nofollow, noarchive, nosnippet";
const CATEGORIES = new Set(["Wrong or made up", "Harmful or unsafe", "Offensive", "Something else"]);

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/send" && request.method === "POST") {
      return withNoIndex(await handleSend(request, env));
    }
    if (request.method !== "GET" && request.method !== "HEAD") {
      return withNoIndex(new Response("Not allowed", { status: 405 }));
    }
    return withNoIndex(await env.ASSETS.fetch(request));
  },
};

function withNoIndex(res) {
  const r = new Response(res.body, res);
  r.headers.set("X-Robots-Tag", NOINDEX);
  r.headers.set("Referrer-Policy", "no-referrer");
  return r;
}

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

async function handleSend(request, env) {
  // Read the body ourselves: Content-Length can be missing (chunked uploads).
  const raw = await request.text();
  if (raw.length > 20000) return json({ ok: false }, 413);
  let data;
  try { data = JSON.parse(raw); } catch { return json({ ok: false }, 400); }
  if (!data || typeof data !== "object" || Array.isArray(data)) return json({ ok: false }, 400);

  // Bots: the hidden field is filled, or the form was sent within 3 seconds
  // (a missing or non-numeric time counts as too fast).
  // Answer "ok" so they don't learn anything; just don't send.
  if (data.website || !(Number(data.elapsed) >= 3000)) return json({ ok: true });

  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const { success } = await env.PER_IP.limit({ key: ip });
  if (!success) return json({ ok: false, error: "Too many reports. Try again in a minute." }, 429);

  const day = new Date().toISOString().slice(0, 10);
  const sentToday = Number(await env.REPORT_COUNT.get(day)) || 0;
  if (sentToday >= Number(env.DAILY_CAP || 50)) {
    return json({ ok: false, error: "Couldn't send right now. Try again tomorrow." }, 429);
  }

  const clip = (v, n) => String(v ?? "").trim().slice(0, n);
  const category = CATEGORIES.has(data.category) ? data.category : "Something else";
  const details = clip(data.details, 4000);
  const answer = clip(data.answer, 4000);
  const model = clip(data.model, 80);
  const contact = clip(data.contact, 200);
  if (details.length < 3) return json({ ok: false, error: "Tell us what went wrong." }, 400);

  const text = [
    `Category: ${category}`,
    model && `Model: ${model}`,
    contact && `Reply to: ${contact}`,
    "",
    "What went wrong:",
    details,
    answer && "\nThe answer:\n" + answer,
  ].filter((l) => l !== "" && l !== undefined && l !== false).join("\n");

  try {
    await env.EMAIL.send({
      from: { name: env.REPORT_FROM_NAME, email: env.REPORT_FROM_EMAIL },
      to: [env.REPORT_TO],
      subject: `[Control] Answer report: ${category}`,
      text,
      ...(/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contact) ? { replyTo: contact } : {}),
    });
  } catch (err) {
    console.error("send failed", err?.message);
    return json({ ok: false, error: "Couldn't send right now. Try again later." }, 502);
  }
  await env.REPORT_COUNT.put(day, String(sentToday + 1), { expirationTtl: 2 * 86400 });
  return json({ ok: true });
}
