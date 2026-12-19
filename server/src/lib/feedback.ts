/**
 * Talk to us: messages Max members send straight to the team from the app
 * (Arpit, 19 Dec 2026: the $10 plan gets a "special complaint box in app
 * where they can complaint directly to us"). Kept in Postgres to be read;
 * no mail service, nothing sent anywhere else. Every row is a Max member's,
 * so every row is marked priority.
 */
import type { SqlQuery } from "./users.js";

export interface FeedbackMessage {
  userId: string;
  /** The plan the database had for them when they sent it. */
  plan: string;
  text: string;
  deviceId: string;
  platform: string;
  appVersion: string;
}

const DDL = [
  `create table if not exists glyf_feedback (
     id bigserial primary key,
     user_id text not null,
     plan text not null,
     email text,
     text text not null,
     device_id text not null default '',
     platform text not null default '',
     app_version text not null default '',
     priority boolean not null default false,
     created_at timestamptz not null default now()
   )`,
  `create index if not exists glyf_feedback_at on glyf_feedback (priority desc, created_at desc)`,
];

export class Feedback {
  private schema: Promise<void> | null = null;
  private sqlPromise: Promise<SqlQuery> | null = null;

  constructor(private readonly source: string | SqlQuery | undefined = process.env.DATABASE_URL) {}

  get enabled(): boolean {
    return Boolean(this.source);
  }

  private sql(): Promise<SqlQuery> {
    if (!this.sqlPromise) {
      const source = this.source;
      if (!source) return Promise.reject(new Error("no database"));
      this.sqlPromise = typeof source === "function"
        ? Promise.resolve(source)
        : import("@neondatabase/serverless").then(({ neon }) => {
          const client = neon(source);
          return (async (text, params) =>
            await client.query(text, params as unknown[]) as Record<string, unknown>[]) as SqlQuery;
        });
    }
    return this.sqlPromise;
  }

  private ensureSchema(): Promise<void> {
    if (!this.schema) {
      this.schema = (async () => {
        const sql = await this.sql();
        for (const statement of DDL) {
          try {
            await sql(statement);
          } catch {
            // Two cold instances creating the same table: it exists either way.
          }
        }
      })();
    }
    return this.schema;
  }

  /** Keeps the message, with the email sign-in gave the account (so the
   *  team can write back) and priority for Max. */
  async add(m: FeedbackMessage): Promise<void> {
    await this.ensureSchema();
    const sql = await this.sql();
    await sql(
      `insert into glyf_feedback (user_id, plan, email, text, device_id, platform, app_version, priority)
       values ($1, $2, (select email from glyf_users where user_id = $1), $3, $4, $5, $6, $7)`,
      [m.userId, m.plan, m.text, m.deviceId, m.platform, m.appVersion, m.plan === "max"]);
  }
}
