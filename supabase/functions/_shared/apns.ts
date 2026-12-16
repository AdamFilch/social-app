import { admin } from "./supabase.ts";

const HOSTS: Record<string, string> = {
  sandbox: "api.sandbox.push.apple.com",
  production: "api.push.apple.com",
};
const TOKEN_TTL_MS = 50 * 60 * 1000;

let cached: { jwt: Promise<string>; at: number } | null = null;

const b64url = (data: ArrayBuffer | string) => {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

function providerToken(): Promise<string> {
  if (!cached || Date.now() - cached.at >= TOKEN_TTL_MS) {
    const jwt = signToken();
    cached = { jwt, at: Date.now() };
    jwt.catch(() => cached = null);
  }
  return cached.jwt;
}

async function signToken(): Promise<string> {
  const pem = Deno.env.get("APNS_PRIVATE_KEY")!.replace(/-----[^-]+-----|\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const iat = Math.floor(Date.now() / 1000);
  const input = `${b64url(JSON.stringify({ alg: "ES256", kid: Deno.env.get("APNS_KEY_ID") }))}.${
    b64url(JSON.stringify({ iss: Deno.env.get("APNS_TEAM_ID"), iat }))
  }`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input));
  return `${input}.${b64url(sig)}`;
}

type Device = { id: string; voip_token: string; apns_env: string };

async function send(device: Device, payload: Record<string, unknown>) {
  try {
    const host = HOSTS[device.apns_env];
    const relay = new URL(Deno.env.get("SUPABASE_URL")!).protocol === "http:" && Deno.env.get("APNS_RELAY_URL") || undefined;
    const headers: Record<string, string> = {
      authorization: `bearer ${relay ? "relay" : await providerToken()}`,
      "apns-push-type": "voip",
      "apns-topic": `${Deno.env.get("APNS_BUNDLE_ID")}.voip`,
      "apns-priority": "10",
      "apns-expiration": "0",
    };
    if (relay) headers["x-apns-host"] = host;
    const res = await fetch(`${relay ?? `https://${host}`}/3/device/${device.voip_token}`, {
      method: "POST",
      headers,
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(5000),
    });
    if (res.ok) {
      await res.body?.cancel();
      return;
    }
    const reason = (await res.json().catch(() => ({}))).reason;
    if (res.status === 410 || (res.status === 400 && reason === "BadDeviceToken")) {
      await admin.from("devices").delete().eq("id", device.id);
    } else {
      console.error("apns", res.status, reason);
    }
  } catch (e) {
    console.error("apns", e);
  }
}

export async function pushVoip(userId: string, payload: Record<string, unknown>) {
  try {
    const { data, error } = await admin.from("devices").select("id, voip_token, apns_env")
      .eq("user_id", userId).not("voip_token", "is", null);
    if (error) throw error;
    await Promise.all((data as Device[]).map((d) => send(d, payload)));
  } catch (e) {
    console.error("apns", e);
  }
}
