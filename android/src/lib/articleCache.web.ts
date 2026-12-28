const cache = new Map<string, string>();

export async function readCachedArticle(name: string): Promise<string | null> {
  return cache.get(name) ?? null;
}

export function hasCachedArticle(name: string): boolean {
  return cache.has(name);
}

export async function writeCachedArticle(name: string, html: string): Promise<void> {
  cache.set(name, html);
}

export function pruneCachedArticles(keep: ReadonlySet<string>): void {
  for (const name of [...cache.keys()]) {
    if (!keep.has(name)) cache.delete(name);
  }
}
