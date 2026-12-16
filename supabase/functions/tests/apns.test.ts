import { assert, assertEquals } from "jsr:@std/assert@1";
import { createClient } from "npm:@supabase/supabase-js@2.118.0";

const url = Deno.env.get("API_URL")!;
const anonKey = Deno.env.get("ANON_KEY")!;
const admin = createClient(url, Deno.env.get("SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

const PARTNER = "22222222-2222-2222-2222-222222222222";

async function signIn(email: string) {
  const client = createClient(url, anonKey, { auth: { persistSession: false } });
  const { data, error } = await client.auth.signInWithPassword({ email, password: "password" });
  if (error) throw error;
  return data.session!.access_token;
}

const adam = await signIn("adam@example.com");
const partner = await signIn("partner@example.com");

async function call(fn: string, jwt: string, body: unknown) {
  const res = await fetch(`${url}/functions/v1/${fn}`, {
    method: "POST",
    headers: { Authorization: `Bearer ${jwt}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: res.status, body: await res.json() };
}

async function reset() {
  const { error } = await admin.from("calls").delete().neq("room_name", "seed-room-1");
  if (error) throw error;
}

type Push = { host: string | null; token: string; headers: Headers; body: Record<string, string> };
let pushes: Push[] = [];
const relay = Deno.serve({ port: 18787, hostname: "0.0.0.0", onListen() {} }, async (req) => {
  const token = new URL(req.url).pathname.split("/").pop()!;
  pushes.push({ host: req.headers.get("x-apns-host"), token, headers: req.headers, body: await req.json() });
  if (token === "gone-voip") return Response.json({ reason: "Unregistered" }, { status: 410 });
  if (token === "bad-voip") return Response.json({ reason: "BadDeviceToken" }, { status: 400 });
  if (token === "down-voip") return Response.json({ reason: "InternalServerError" }, { status: 500 });
  return new Response(null, { status: 200 });
});

async function start() {
  await reset();
  pushes = [];
  const res = await call("start-call", adam, { kind: "video" });
  assertEquals(res.status, 200);
  assert(res.body.token);
  return res.body.call;
}

Deno.test("AC1: a new call sends one ring push per callee device with a voip_token, with the right host and headers", async () => {
  const c = await start();
  assertEquals(pushes.length, 2);
  const byToken = Object.fromEntries(pushes.map((p) => [p.token, p]));
  assertEquals(byToken["partner-voip"].host, "api.sandbox.push.apple.com");
  assertEquals(byToken["partner-voip-prod"].host, "api.push.apple.com");
  for (const p of pushes) {
    assertEquals(p.body, { type: "ring", call_id: c.id, caller_name: "Adam", kind: "video" });
    assertEquals(p.headers.get("apns-push-type"), "voip");
    assertEquals(p.headers.get("apns-topic"), "com.example.buttercup.voip");
    assertEquals(p.headers.get("apns-priority"), "10");
    assertEquals(p.headers.get("apns-expiration"), "0");
    assert(p.headers.get("authorization"));
  }
});

Deno.test("AC2: the retry and incoming paths send no push", async () => {
  await start();
  pushes = [];
  assertEquals((await call("start-call", adam, { kind: "video" })).status, 200);
  const incoming = await call("start-call", partner, { kind: "audio" });
  assertEquals(incoming.body.incoming, true);
  assertEquals(pushes.length, 0);
});

Deno.test("AC3: cancelled and missed send a cancel push; declined and ended send none", async () => {
  for (const reason of ["cancelled", "missed", "declined", "ended"]) {
    const c = await start();
    if (reason === "ended") await call("answer-call", partner, { call_id: c.id });
    pushes = [];
    const res = await call("end-call", reason === "declined" ? partner : adam, { call_id: c.id, reason });
    assertEquals(res.status, 200, reason);
    if (reason === "cancelled" || reason === "missed") {
      assertEquals(pushes.length, 2, reason);
      for (const p of pushes) assertEquals(p.body, { type: "cancel", call_id: c.id, status: reason });
    } else {
      assertEquals(pushes.length, 0, reason);
    }
  }
});

Deno.test("AC4: 410 and BadDeviceToken delete the device; an APNs failure still returns the call with a token", async () => {
  const rows = [["gone", "gone-voip"], ["bad", "bad-voip"], ["down", "down-voip"]].map(([n, voip]) => ({
    user_id: PARTNER,
    apns_token: `${n}-apns`,
    voip_token: voip,
    apns_env: "sandbox",
  }));
  try {
    assertEquals((await admin.from("devices").insert(rows)).error, null);
    await start();
    const left = (await admin.from("devices").select("voip_token").eq("user_id", PARTNER)).data!.map((d) => d.voip_token);
    assert(!left.includes("gone-voip"));
    assert(!left.includes("bad-voip"));
    assert(left.includes("down-voip"));
    assert(left.includes("partner-voip"));
  } finally {
    await admin.from("devices").delete().in("apns_token", rows.map((r) => r.apns_token));
  }
});

Deno.test("apns.ts: signs an ES256 JWT, picks the host per apns_env, and never throws on a network error", async () => {
  const { privateKey, publicKey } = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", privateKey));
  Deno.env.set("SUPABASE_URL", url);
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", Deno.env.get("SERVICE_ROLE_KEY")!);
  Deno.env.set("APNS_PRIVATE_KEY", btoa(String.fromCharCode(...pkcs8)));
  Deno.env.set("APNS_KEY_ID", "KEYID12345");
  Deno.env.set("APNS_TEAM_ID", "TEAMID1234");
  Deno.env.set("APNS_BUNDLE_ID", "com.example.buttercup");
  const { pushVoip } = await import("../_shared/apns.ts");
  const realFetch = globalThis.fetch;
  const seen: { url: string; init: RequestInit }[] = [];
  let fail = false;
  globalThis.fetch = (input, init) => {
    const u = String(input instanceof Request ? input.url : input);
    let hostname: string;
    try {
      hostname = new URL(u).hostname;
    } catch {
      return realFetch(input, init);
    }
    const isApnsHost = hostname === "api.push.apple.com" || hostname === "api.sandbox.push.apple.com";
    if (!isApnsHost) return realFetch(input, init);
    seen.push({ url: u, init: init! });
    return fail ? Promise.reject(new TypeError("network down")) : Promise.resolve(new Response(null, { status: 200 }));
  };
  try {
    await pushVoip(PARTNER, { type: "ring" });
    assertEquals(seen.map((s) => s.url).sort(), [
      "https://api.push.apple.com/3/device/partner-voip-prod",
      "https://api.sandbox.push.apple.com/3/device/partner-voip",
    ]);
    const jwt = (seen[0].init.headers as Record<string, string>).authorization.replace("bearer ", "");
    const [h, p, s] = jwt.split(".");
    const dec = (x: string) => Uint8Array.from(atob(x.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
    assertEquals(JSON.parse(new TextDecoder().decode(dec(h))), { alg: "ES256", kid: "KEYID12345" });
    assertEquals(JSON.parse(new TextDecoder().decode(dec(p))).iss, "TEAMID1234");
    assert(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, publicKey, dec(s), new TextEncoder().encode(`${h}.${p}`)));
    fail = true;
    await pushVoip(PARTNER, { type: "ring" });
    assertEquals(seen.length, 4);
  } finally {
    globalThis.fetch = realFetch;
  }
});

Deno.test("close relay", async () => {
  await relay.shutdown();
});
