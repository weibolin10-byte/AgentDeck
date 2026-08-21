import { DeviceSyncStore } from "./sync-store.mjs";

export class PostgresSyncStore extends DeviceSyncStore {
  constructor({ databaseURL, poolFactory } = {}) {
    super();
    this.databaseURL = databaseURL;
    this.poolFactory = poolFactory;
    this.pool = null;
  }

  async database() {
    if (this.pool) return this.pool;
    if (this.poolFactory) {
      this.pool = await this.poolFactory();
      return this.pool;
    }
    const { Pool } = await import("pg");
    this.pool = new Pool({
      connectionString: this.databaseURL,
      max: 10,
      ssl: process.env.NODE_ENV === "production" ? { rejectUnauthorized: false } : false,
    });
    return this.pool;
  }

  async load() {
    if (this.loaded) return;
    this.loaded = true;
    const pool = await this.database();
    await pool.query(`
      CREATE TABLE IF NOT EXISTS agentdeck_accounts (
        id uuid PRIMARY KEY,
        account jsonb NOT NULL,
        updated_at timestamptz NOT NULL DEFAULT now()
      )
    `);
    const result = await pool.query("SELECT account FROM agentdeck_accounts");
    for (const row of result.rows) {
      const account = row.account;
      this.accounts.set(account.id, account);
      this.tokens.set(account.token, account.id);
    }
  }

  async persist() {
    const pool = await this.database();
    const client = await pool.connect();
    try {
      await client.query("BEGIN");
      for (const account of this.accounts.values()) {
        await client.query(
          `INSERT INTO agentdeck_accounts (id, account, updated_at)
           VALUES ($1, $2::jsonb, now())
           ON CONFLICT (id) DO UPDATE
           SET account = EXCLUDED.account, updated_at = now()`,
          [account.id, JSON.stringify(account)],
        );
      }
      await client.query("COMMIT");
    } catch (error) {
      await client.query("ROLLBACK");
      throw error;
    } finally {
      client.release();
    }
  }

  async close() {
    await this.pool?.end?.();
  }
}
