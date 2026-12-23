import { readFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { PGlite } from '@electric-sql/pglite';
import { postgis } from '@electric-sql/pglite-postgis';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';

export const open = (loadDataDir) => PGlite.create({ extensions: { postgis, pg_trgm }, loadDataDir });
export const fresh = async () => new Harness(await open(new Blob([readFileSync(new URL('.snapshot', import.meta.url))])));

export class Harness {
  constructor(db) { this.db = db; }
  /** Runs as the database owner. */
  async admin(sql, params = []) { return (await this.db.query(sql, params)).rows; }
  /** Runs exactly as an API request would: role and JWT subject set, inside a transaction. */
  as(user, sql, params = [], role = 'authenticated') {
    return this.db.transaction(async (tx) => {
      await tx.query(`select set_config('request.jwt.claim.sub', $1, true)`, [user ?? '']);
      await tx.exec(`set local role ${role}`);
      const r = await tx.query(sql, params);
      return Object.assign(r.rows, { affected: r.affectedRows });
    });
  }
  async user(username, { isPrivate = false } = {}) {
    const id = randomUUID();
    await this.admin('insert into auth.users (id) values ($1)', [id]);
    await this.as(id, 'insert into profiles (id, username, display_name, is_private) values ($1, $2, $2, $3)', [id, username, isPrivate]);
    return id;
  }
  async sync(user, a = {}) { return (await this.as(user, 'select sync_activity($1) r', [activity(a)]))[0].r; }
}

export const HOME = { lat: -1.2921, lng: 36.8219 };
/** A straight track heading east at constant speed, one point per `step` seconds. */
export function activity({ id = randomUUID(), sport = 'run', metres = 3000, speed = 3, start = Date.now() - 3600e3,
  visibility = 'public', step = 5, alt = () => 1600, ...rest } = {}) {
  const points = [], secs = Math.round(metres / speed);
  const perDeg = (Math.PI / 180) * 6371008.7714 * Math.cos((HOME.lat * Math.PI) / 180);
  for (let t = 0; t <= secs; t += step) points.push([0, start + t * 1000, HOME.lat, HOME.lng + (t * speed) / perDeg, alt(t * speed), 5, speed]);
  return { id, sport, title: 'Morning session', visibility, started_ms: start, ended_ms: start + secs * 1000, duration_s: secs, points, ...rest };
}
