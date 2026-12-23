import test from 'node:test';
import assert from 'node:assert/strict';
import { deleteAccount } from '../functions/delete-account/delete.ts';

function project(files, { failRemove = false } = {}) {
  const deleted = [];
  return { files, deleted, auth: { admin: { deleteUser: async (id) => (deleted.push(id), { error: null }) } },
    storage: { from: (b) => ({
      list: async (folder, { limit, offset }) => {
        const names = new Map();
        for (const f of files[b]) if (f.startsWith(folder + '/')) {
          const [head, ...rest] = f.slice(folder.length + 1).split('/');
          names.set(head, rest.length ? null : 'file');
        }
        return { data: [...names].map(([name, id]) => ({ name, id })).slice(offset, offset + limit), error: null };
      },
      remove: async (paths) => failRemove ? { error: new Error('storage down') } : (files[b] = files[b].filter((f) => !paths.includes(f)), { error: null }),
    }) } };
}
test('removes every file of that athlete only, then the account', async () => {
  const p = project({ avatars: ['u1/a.jpg', 'u2/a.jpg'], 'activity-photos': [...Array(250)].map((_, i) => `u1/act${i % 120}/${i}.jpg`).concat('u2/x/1.jpg') });
  await deleteAccount(p, 'u1');
  assert.deepEqual(p.files, { avatars: ['u2/a.jpg'], 'activity-photos': ['u2/x/1.jpg'] });
  assert.deepEqual(p.deleted, ['u1']);
});
test('keeps the account if files could not be removed', async () => {
  const p = project({ avatars: ['u1/a.jpg'], 'activity-photos': [] }, { failRemove: true });
  await assert.rejects(deleteAccount(p, 'u1'), /storage down/);
  assert.deepEqual(p.deleted, []);
});
