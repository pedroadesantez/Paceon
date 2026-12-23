// A backend for development and end-to-end tests on machines without Docker.
//
// Real: PostgreSQL + PostGIS (PGlite), every migration, row level security, PostgREST.
// Stand-ins, for testing only: email sign-in (every code is 123456, passwords are kept in
// memory) and file storage (in memory, but checked against the real storage policies).
// Missing: Realtime. Data disappears when it stops. Listens on this computer only.
import { createHash, createHmac, randomUUID } from 'node:crypto';
import { spawn, execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { PGLiteSocketServer } from '@electric-sql/pglite-socket';
import { deleteAccount } from '../functions/delete-account/delete.ts';
import { open } from './pg.mjs';

const PORT = Number(process.env.PORT ?? 54321), PG = PORT + 1, REST = PORT + 2;
const SECRET = 'local-development-secret-not-for-production';
const here = (p) => fileURLToPath(new URL(p, import.meta.url));

// PostgREST, pinned by checksum.
const exe = here('.bin/postgrest.exe');
if (!existsSync(exe)) {
  if (process.platform !== 'win32') throw new Error('On macOS and Linux use the Supabase CLI: supabase start');
  mkdirSync(here('.bin'), { recursive: true });
  const zip = Buffer.from(await (await fetch('https://github.com/PostgREST/postgrest/releases/download/v16.8/postgrest-v16.8-windows-x86-64.zip')).arrayBuffer());
  if (createHash('sha256').update(zip).digest('hex') !== 'e78d098287053bd4cdc81158a96028f45257210a2509e4f47828c22ac648e750') throw new Error('PostgREST checksum mismatch');
  writeFileSync(here('.bin/postgrest.zip'), zip);
  execFileSync('C:\\Windows\\System32\\tar.exe', ['-xf', here('.bin/postgrest.zip'), '-C', here('.bin')]);
}

// On Windows PostgREST needs libpq.dll, which comes with any PostgreSQL install. Only the
// library is used; an installed PostgreSQL server is never contacted.
const pgHome = 'C:\\Program Files\\PostgreSQL';
const libpq = process.env.LIBPQ_DIR ?? (existsSync(pgHome) ? readdirSync(pgHome) : []).map((v) => `${pgHome}\\${v}\\bin`).filter((d) => existsSync(`${d}\\libpq.dll`)).at(-1);
if (!libpq) throw new Error('libpq.dll not found. Install PostgreSQL for Windows, or set LIBPQ_DIR to a folder that has it.');

execFileSync(process.execPath, [here('../tests/build-snapshot.mjs')], { stdio: 'inherit' });
const db = await open(new Blob([readFileSync(here('../tests/.snapshot'))]));
const pg = new PGLiteSocketServer({ db, port: PG, host: '127.0.0.1' });
await pg.start();
const rest = spawn(exe, [], { stdio: ['ignore', 'inherit', 'inherit'], env: { ...process.env, PATH: `${libpq};${process.env.PATH}`,
  PGRST_DB_URI: `postgres://postgres:postgres@127.0.0.1:${PG}/postgres?sslmode=disable`, PGRST_DB_SCHEMAS: 'public', PGRST_DB_ANON_ROLE: 'anon',
  PGRST_DB_EXTRA_SEARCH_PATH: 'public,extensions', PGRST_DB_POOL: '1', PGRST_DB_PREPARED_STATEMENTS: 'false', PGRST_DB_CHANNEL_ENABLED: 'false', PGRST_DB_MAX_ROWS: '200',
  PGRST_JWT_SECRET: SECRET, PGRST_SERVER_PORT: String(REST), PGRST_SERVER_HOST: '127.0.0.1', PGRST_LOG_LEVEL: 'error' } });
rest.on('exit', (c) => { console.error('PostgREST stopped', c); process.exit(1); });

// PGlite has one connection, so requests take turns.
let turn = Promise.resolve();
const queue = (job) => { const r = turn.then(job); turn = r.catch(() => {}); return r; };

const b64 = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64url');
const sign = (claims) => { const h = `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64(claims)}`; return `${h}.${createHmac('sha256', SECRET).update(h).digest('base64url')}`; };
const verify = (token) => {
  const [h, p, s] = (token ?? '').split('.');
  if (!s || createHmac('sha256', SECRET).update(`${h}.${p}`).digest('base64url') !== s) return null;
  const c = JSON.parse(Buffer.from(p, 'base64url')); return c.exp > Date.now() / 1000 ? c : null;
};

const users = new Map(), refresh = new Map(), files = new Map();
const publicUser = (u) => ({ id: u.id, aud: 'authenticated', role: 'authenticated', email: u.email, app_metadata: {}, user_metadata: {}, identities: [], created_at: u.created, email_confirmed_at: u.confirmed ? u.created : null });
const session = (u) => {
  const exp = Math.floor(Date.now() / 1000) + 3600, token = randomUUID(); refresh.set(token, u.email);
  return { access_token: sign({ sub: u.id, role: 'authenticated', aud: 'authenticated', email: u.email, exp }), token_type: 'bearer', expires_in: 3600, expires_at: exp, refresh_token: token, user: publicUser(u) };
};
const fail = (status, code, msg) => Object.assign(new Error(msg), { status, body: { code: status, error_code: code, msg } });

async function auth(path, url, body, claims) {
  const u = users.get(body.email?.toLowerCase());
  if (path === '/signup') {
    if (u?.confirmed) throw fail(422, 'user_already_exists', 'User already registered');
    const n = u ?? { id: randomUUID(), email: body.email.toLowerCase(), created: new Date().toISOString() };
    n.password = body.password;
    if (!u) await queue(() => db.query('insert into auth.users (id, email) values ($1, $2)', [n.id, n.email]));
    users.set(n.email, n); return publicUser(n);
  }
  if (path === '/verify') {
    if (!u || body.token !== '123456') throw fail(403, 'otp_expired', 'Token has expired or is invalid');
    u.confirmed = true; return session(u);
  }
  if (path === '/token' && url.searchParams.get('grant_type') === 'password') {
    if (!u || u.password !== body.password) throw fail(400, 'invalid_credentials', 'Invalid login credentials');
    if (!u.confirmed) throw fail(400, 'email_not_confirmed', 'Email not confirmed');
    return session(u);
  }
  if (path === '/token') {
    const email = refresh.get(body.refresh_token); refresh.delete(body.refresh_token);
    if (!users.has(email)) throw fail(400, 'refresh_token_not_found', 'Invalid Refresh Token'); return session(users.get(email));
  }
  if (path === '/recover' || path === '/resend') return {};
  if (path === '/logout') return {};
  if (path === '/user') {
    const me = [...users.values()].find((x) => x.id === claims?.sub);
    if (!me) throw fail(401, 'no_authorization', 'Sign in first');
    if (body.password) me.password = body.password; return publicUser(me);
  }
  throw fail(404, 'not_found', path);
}

const asUser = (claims, sql, params) => queue(() => db.transaction(async (tx) => {
  await tx.query(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify(claims ?? {})]);
  await tx.exec(`set local role ${claims ? 'authenticated' : 'anon'}`); return (await tx.query(sql, params)).rows;
}));
const readable = async (claims, bucket, name) => (await asUser(claims, 'select 1 from storage.objects where bucket_id = $1 and name = $2', [bucket, name])).length > 0;
const denied = () => Object.assign(new Error('denied'), { status: 400, body: { statusCode: '403', error: 'Unauthorized', message: 'new row violates row-level security policy' } });

async function storage(method, path, url, raw, type, claims) {
  const [, kind, ...parts] = path.split('/');
  if (method === 'POST' && kind === 'object' && parts[0] === 'sign') {
    const bucket = parts[1], out = [];
    for (const p of JSON.parse(raw).paths) out.push(await readable(claims, bucket, p)
      ? { path: p, signedURL: `/object/sign/${bucket}/${p}?token=${sign({ url: `${bucket}/${p}`, exp: Date.now() / 1000 + 3600 })}`, error: null } : { path: p, signedURL: null, error: 'Either the object does not exist or you do not have access to it' });
    return out;
  }
  if (method === 'GET' && parts[0] === 'sign') { const key = parts.slice(1).join('/'); if (verify(url.searchParams.get('token'))?.url !== key) throw denied(); return files.get(key); }
  if (method === 'GET' && parts[0] === 'public') return parts[1] === 'avatars' ? files.get(parts.slice(1).join('/')) : null;
  const bucket = parts[0], name = parts.slice(1).join('/');
  if (method === 'POST') {
    // The app sends multipart; keep the part's bytes.
    const boundary = /boundary=(.+)$/.exec(type)?.[1]; let data = raw, mime = type;
    if (boundary) {
      const head = raw.lastIndexOf('content-type: image'), start = raw.indexOf('\r\n\r\n', head) + 4;
      mime = /content-type: (\S+)/i.exec(raw.subarray(head, start).toString())?.[1]; data = raw.subarray(start, raw.lastIndexOf(`\r\n--${boundary}`));
    }
    if (files.has(`${bucket}/${name}`)) throw Object.assign(new Error('dup'), { status: 400, body: { statusCode: '409', error: 'Duplicate', message: 'The resource already exists' } });
    try { await asUser(claims, 'insert into storage.objects (bucket_id, name) values ($1, $2)', [bucket, name]); } catch { throw denied(); }
    files.set(`${bucket}/${name}`, { mime, data }); return { Key: `${bucket}/${name}`, Id: randomUUID() };
  }
  if (method === 'DELETE') {
    const gone = [];
    for (const p of JSON.parse(raw).prefixes) if ((await asUser(claims, 'delete from storage.objects where bucket_id = $1 and name = $2 returning name', [bucket, p])).length) { files.delete(`${bucket}/${p}`); gone.push({ name: p }); }
    return gone;
  }
  return null;
}

async function removeAccount(claims, body) {
  const me = [...users.values()].find((u) => u.id === claims?.sub);
  if (!me) throw Object.assign(new Error(), { status: 401, body: { error: 'Sign in first' } });
  if (me.password !== body.password) throw Object.assign(new Error(), { status: 403, body: { error: 'That password is not correct' } });
  const bucket = (b) => ({
    list: async (folder, { limit, offset }) => {
      const names = new Map();
      for (const k of files.keys()) if (k.startsWith(`${b}/${folder}/`)) { const [head, ...more] = k.slice(b.length + folder.length + 2).split('/'); names.set(head, more.length ? null : k); }
      return { data: [...names].map(([name, id]) => ({ name, id })).slice(offset, offset + limit), error: null };
    },
    remove: async (paths) => { for (const p of paths) { files.delete(`${b}/${p}`); await queue(() => db.query('delete from storage.objects where bucket_id = $1 and name = $2', [b, p])); } return { error: null }; },
  });
  await deleteAccount({ storage: { from: bucket }, auth: { admin: { deleteUser: async (id) => { await queue(() => db.query('delete from auth.users where id = $1', [id])); users.delete(me.email); return { error: null }; } } } }, me.id);
  return { deleted: true };
}

const http = createServer(async (req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`), chunks = [];
  for await (const c of req) chunks.push(c);
  const raw = Buffer.concat(chunks), token = req.headers.authorization?.replace(/^Bearer /i, ''), claims = verify(token);
  const send = (status, body) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); };
  try {
    if (url.pathname.startsWith('/rest/v1/')) {
      const headers = { ...req.headers }; delete headers.host; delete headers['content-length']; delete headers.connection;
      if (!claims) delete headers.authorization; // The publishable key means "signed out".
      const r = await queue(async () => { const x = await fetch(`http://127.0.0.1:${REST}${req.url.slice(8)}`, { method: req.method, headers, body: raw.length ? raw : undefined }); return { status: x.status, headers: x.headers, body: Buffer.from(await x.arrayBuffer()) }; });
      const out = Object.fromEntries(r.headers); delete out['content-encoding']; delete out['transfer-encoding']; delete out['content-length'];
      res.writeHead(r.status, out); return res.end(r.body);
    }
    const body = () => { try { return JSON.parse(raw); } catch { return {}; } };
    if (url.pathname.startsWith('/auth/v1/')) return send(200, await auth(url.pathname.slice(8), url, body(), claims));
    if (url.pathname.startsWith('/storage/v1/')) {
      const r = await storage(req.method, decodeURIComponent(url.pathname.slice(11)), url, raw, req.headers['content-type'] ?? '', claims);
      if (r?.data instanceof Uint8Array) { res.writeHead(200, { 'content-type': r.mime }); return res.end(r.data); }
      return r ? send(200, r) : send(404, { message: 'Not found' });
    }
    if (url.pathname === '/functions/v1/delete-account') return send(200, await removeAccount(claims, body()));
    send(404, { message: 'Not part of the local backend' });
  } catch (e) { if (!e.status) console.error(req.method, url.pathname, e.message); send(e.status ?? 500, e.body ?? { message: e.message }); }
});
http.keepAliveTimeout = 65_000; // Like a hosted project. A short one races with the app reusing connections.
http.listen(PORT, '127.0.0.1', async () => {
  for (let i = 0; i < 100; i++) { try { if ((await fetch(`http://127.0.0.1:${REST}/`)).ok) break; } catch {} await new Promise((r) => setTimeout(r, 200)); }
  console.log(`READY http://localhost:${PORT}`);
});
