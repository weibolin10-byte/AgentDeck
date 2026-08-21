import { createPrivateKey, sign } from "node:crypto";
import { connect } from "node:http2";
import { readFile } from "node:fs/promises";

export class APNsClient {
  constructor({
    keyId,
    teamId,
    bundleId,
    privateKey,
    environment = "development",
    now = () => Date.now(),
  }) {
    this.keyId = required(keyId, "APNS_KEY_ID");
    this.teamId = required(teamId, "APPLE_TEAM_ID");
    this.bundleId = required(bundleId, "APNS_BUNDLE_ID");
    this.privateKey = createPrivateKey(required(privateKey, "APNS private key"));
    this.environment = environment;
    this.now = now;
    this.cachedToken = null;
    this.tokenCreatedAt = 0;
  }

  static async fromEnvironment(environment = process.env) {
    if (!environment.APNS_KEY_ID || !environment.APPLE_TEAM_ID) return null;
    const privateKey = environment.APNS_PRIVATE_KEY
      ? environment.APNS_PRIVATE_KEY.replaceAll("\\n", "\n")
      : await readFile(required(environment.APNS_KEY_PATH, "APNS_KEY_PATH"), "utf8");
    return new APNsClient({
      keyId: environment.APNS_KEY_ID,
      teamId: environment.APPLE_TEAM_ID,
      bundleId: environment.APNS_BUNDLE_ID || "com.agentdeck.app",
      privateKey,
      environment: environment.APNS_ENVIRONMENT || "development",
    });
  }

  async send(deviceToken, { title, body, data = {} }) {
    const host = this.environment === "production"
      ? "https://api.push.apple.com"
      : "https://api.sandbox.push.apple.com";
    const payload = JSON.stringify({
      aps: { alert: { title, body }, sound: "default" },
      ...data,
    });
    if (Buffer.byteLength(payload) > 4_096) throw new Error("APNs payload exceeds 4 KB");

    const session = connect(host);
    return await new Promise((resolve, reject) => {
      session.once("error", reject);
      const request = session.request({
        ":method": "POST",
        ":path": `/3/device/${deviceToken}`,
        authorization: `bearer ${this.providerToken()}`,
        "apns-topic": this.bundleId,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "content-type": "application/json",
      });
      let responseBody = "";
      let status = 0;
      request.setEncoding("utf8");
      request.on("response", (headers) => { status = Number(headers[":status"] || 0); });
      request.on("data", (chunk) => { responseBody += chunk; });
      request.on("end", () => {
        session.close();
        if (status === 200) resolve({ ok: true });
        else reject(new Error(`APNs rejected notification (${status}): ${responseBody}`));
      });
      request.on("error", (error) => {
        session.close();
        reject(error);
      });
      request.end(payload);
    });
  }

  providerToken() {
    if (this.cachedToken && this.now() - this.tokenCreatedAt < 50 * 60 * 1_000) {
      return this.cachedToken;
    }
    const header = encode({ alg: "ES256", kid: this.keyId });
    const claims = encode({ iss: this.teamId, iat: Math.floor(this.now() / 1_000) });
    const content = `${header}.${claims}`;
    const signature = sign("sha256", Buffer.from(content), {
      key: this.privateKey,
      dsaEncoding: "ieee-p1363",
    }).toString("base64url");
    this.cachedToken = `${content}.${signature}`;
    this.tokenCreatedAt = this.now();
    return this.cachedToken;
  }
}

function encode(value) {
  return Buffer.from(JSON.stringify(value)).toString("base64url");
}

function required(value, name) {
  if (!value) throw new Error(`${name} is required`);
  return value;
}
