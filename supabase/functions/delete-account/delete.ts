// deno-lint-ignore-file no-explicit-any
/** Lists every file below a folder. Storage lists one level at a time, 100 entries a page. */
export async function listAll(bucket: any, folder: string): Promise<string[]> {
  const files: string[] = [];
  for (let offset = 0;; offset += 100) {
    const { data, error } = await bucket.list(folder, { limit: 100, offset });
    if (error) throw error;
    for (const item of data) {
      const path = `${folder}/${item.name}`;
      if (item.id === null) files.push(...await listAll(bucket, path));
      else files.push(path);
    }
    if (data.length < 100) return files;
  }
}

/** Files go first: if that fails the account still exists and the person can try again. */
export async function deleteAccount(admin: any, userId: string): Promise<void> {
  for (const name of ["avatars", "activity-photos"]) {
    const bucket = admin.storage.from(name);
    const files = await listAll(bucket, userId);
    for (let i = 0; i < files.length; i += 100) {
      const { error } = await bucket.remove(files.slice(i, i + 100));
      if (error) throw error;
    }
  }
  const { error } = await admin.auth.admin.deleteUser(userId);
  if (error) throw error;
}
