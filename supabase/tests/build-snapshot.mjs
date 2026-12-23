// Applies every migration to an empty database once; each test file starts from that copy.
import { existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { open } from './db.mjs';
const here = new URL('.', import.meta.url);
const dir = new URL('../migrations/', here);
const files = readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
const hash = createHash('sha256');
for (const u of [new URL('supabase-stub.sql', here), new URL('package.json', here), ...files.map((f) => new URL(f, dir))]) hash.update(u.pathname).update(readFileSync(u));
const key = hash.digest('hex'), snap = new URL('.snapshot', here), stamp = new URL('.snapshot.key', here);
if (existsSync(snap) && existsSync(stamp) && readFileSync(stamp, 'utf8') === key) { console.log('snapshot is current'); process.exit(0); }
const db = await open();
await db.exec(readFileSync(new URL('supabase-stub.sql', here), 'utf8'));
for (const f of files) {
  try { await db.exec(readFileSync(new URL(f, dir), 'utf8')); }
  catch (e) { console.error(`${f}: ${e.message}`, e.detail ?? '', e.where ?? '', e.position ?? ''); process.exit(1); }
  console.log('applied', f);
}
writeFileSync(snap, Buffer.from(await (await db.dumpDataDir('none')).arrayBuffer()));
writeFileSync(stamp, key);
await db.close();
