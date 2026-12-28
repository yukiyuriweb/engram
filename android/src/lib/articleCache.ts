import { Directory, File, Paths } from 'expo-file-system';

const directory = new Directory(Paths.document, 'articles');

export async function readCachedArticle(name: string): Promise<string | null> {
  try {
    const file = new File(directory, name);
    return file.exists ? await file.text() : null;
  } catch {
    return null;
  }
}

export function hasCachedArticle(name: string): boolean {
  return new File(directory, name).exists;
}

export async function writeCachedArticle(name: string, html: string): Promise<void> {
  directory.create({ intermediates: true, idempotent: true });
  // Write under a temporary name first, so an interrupted write is never read back as a complete article.
  const temporary = new File(directory, `${name}.tmp`);
  await temporary.write(html);
  await temporary.move(new File(directory, name), { overwrite: true });
}

/** Deletes cached articles that were removed or re-fetched on the Mac. */
export function pruneCachedArticles(keep: ReadonlySet<string>): void {
  if (!directory.exists) return;
  for (const entry of directory.list()) {
    if (entry instanceof File && !entry.name.endsWith('.tmp') && !keep.has(entry.name)) entry.delete();
  }
}
