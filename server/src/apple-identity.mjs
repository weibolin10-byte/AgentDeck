import { createHash, createPublicKey, verify } from "node:crypto";
import { ClientError } from "./agent-harness.mjs";

const APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys";

export class AppleIdentityVerifier {
  constructor({ clientId, fetchImpl = fetch, now = () => Date.now() } = {}) {
    this.clientId = clientId;
    this.fetchImpl = fetchImpl;
    this.now = now;
    this.cachedKeys = null;
    this.keysExpireAt = 0;
  }

  async verify(identityToken, rawNonce) {
    if (!this.clientId) throw new ClientError("Sign in with Apple is not configured", 503);
    const token = clean(identityToken, "identityToken", 8_000);
    const [encodedHeader, encodedPayload, signature] = token.split(".");
    if (!encodedHeader || !encodedPayload || !signature) {
      throw new ClientError("Invalid Apple identity token", 401);
    }

    const header = decodeJSON(encodedHeader);
    const payload = decodeJSON(encodedPayload);
    if (header.alg !== "RS256" || !header.kid) {
      throw new ClientError("Unsupported Apple identity token", 401);
    }

    const keys = await this.appleKeys();
    const key = keys.find((item) => item.kid === header.kid);
    if (!key) throw new ClientError("Unknown Apple signing key", 401);

    const isValid = verify(
      "RSA-SHA256",
      Buffer.from(`${encodedHeader}.${encodedPayload}`),
      createPublicKey({ key, format: "jwk" }),
      Buffer.from(signature, "base64url"),
    );
    if (!isValid) throw new ClientError("Invalid Apple token signature", 401);

    const audience = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    if (
      payload.iss !== "https://appleid.apple.com"
      || !audience.includes(this.clientId)
      || Number(payload.exp || 0) * 1_000 <= this.now()
      || !payload.sub
    ) {
      throw new ClientError("Expired or invalid Apple identity token", 401);
    }

    if (rawNonce) {
      const expectedNonce = createHash("sha256").update(rawNonce).digest("hex");
      if (payload.nonce !== expectedNonce) throw new ClientError("Invalid Apple nonce", 401);
    }

    return {
      subject: payload.sub,
      email: typeof payload.email === "string" ? payload.email : null,
      emailVerified: payload.email_verified === true || payload.email_verified === "true",
    };
  }

  async appleKeys() {
    if (this.cachedKeys && this.keysExpireAt > this.now()) return this.cachedKeys;
    const response = await this.fetchImpl(APPLE_KEYS_URL);
    if (!response.ok) throw new Error("Unable to retrieve Apple signing keys");
    const body = await response.json();
    this.cachedKeys = body.keys || [];
    this.keysExpireAt = this.now() + 60 * 60 * 1_000;
    return this.cachedKeys;
  }
}

function decodeJSON(value) {
  try {
    return JSON.parse(Buffer.from(value, "base64url").toString("utf8"));
  } catch {
    throw new ClientError("Invalid Apple identity token", 401);
  }
}

function clean(value, field, maxLength) {
  if (typeof value !== "string" || !value.trim()) throw new ClientError(`${field} is required`);
  return value.trim().slice(0, maxLength);
}
