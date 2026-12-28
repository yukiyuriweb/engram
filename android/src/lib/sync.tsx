import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { AppState } from 'react-native';
import storage from '@/lib/storage';
import { getSecretSync, setSecretSync } from '@/lib/secureStorage';

export interface Feed {
  url: string;
  title: string;
  siteURL?: string;
  failures?: number;
}

export interface FeedArticle {
  id: string;
  feed: string;
  title: string;
  link: string;
  date: string;
  /** Timestamp when the article was marked read; null means unread. */
  readAt: string | null;
  image?: string;
  excerpt?: string;
}

type WireFeedArticle = Omit<FeedArticle, 'readAt'> & { readAt?: string | null; read?: boolean };
const LEGACY_READ_AT = '0001-01-01T00:00:00.000Z';

export function isArticleRead(article: Pick<FeedArticle, 'readAt'>): boolean {
  return article.readAt != null && article.readAt.length > 0;
}

function normalizeArticle(raw: WireFeedArticle): FeedArticle {
  const { read, readAt, ...rest } = raw;
  return { ...rest, readAt: readAt ?? (read ? LEGACY_READ_AT : null) };
}

export interface PairingConfig {
  serverURL: string;
  token: string;
}

interface CachedSnapshot {
  feeds: Feed[];
  articles: FeedArticle[];
  syncedAt: string;
}

interface SyncContextValue {
  config: PairingConfig | null;
  feeds: Feed[];
  articles: FeedArticle[];
  keptReadKeys: ReadonlySet<string>;
  pendingReadCount: number;
  syncedAt: string | null;
  isSyncing: boolean;
  lastError: string | null;
  saveConfig: (next: PairingConfig) => void;
  clearConfig: () => void;
  syncNow: (overrideConfig?: PairingConfig) => Promise<boolean>;
  pingServer: (candidate: PairingConfig) => Promise<boolean>;
  markRead: (article: FeedArticle) => void;
  markReadBatch: (articles: FeedArticle[], options?: { keepInList?: boolean }) => void;
  articleKey: (article: FeedArticle) => string;
}

const CONFIG_KEY = 'syncConfig';
const TOKEN_KEY = 'syncToken';
const CACHE_KEY = 'feedsCache';
const PENDING_KEY = 'pendingReadKeys';
const REQUEST_TIMEOUT_MS = 10_000;

function readConfig(): PairingConfig | null {
  const stored = readJSON<{ serverURL?: string; token?: string }>(CONFIG_KEY);
  if (!stored?.serverURL) return null;
  const secretToken = getSecretSync(TOKEN_KEY);
  const token = secretToken ?? stored.token ?? '';
  if (!token) return null;
  // Migrate legacy plaintext token into SecureStore on first read.
  if (!secretToken && stored.token && setSecretSync(TOKEN_KEY, stored.token)) {
    writeJSON(CONFIG_KEY, { serverURL: stored.serverURL });
  }
  return { serverURL: stored.serverURL, token };
}

async function fetchWithTimeout(input: string, init: RequestInit = {}): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    return await fetch(input, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

export function articleKey(article: Pick<FeedArticle, 'feed' | 'id'>): string {
  return `${article.feed}\n${article.id}`;
}

export function normalizeServerURL(raw: string): string {
  return raw.trim().replace(/\/+$/, '');
}

export function parsePairingURL(raw: string): PairingConfig | null {
  try {
    const parsed = new URL(raw.trim());
    if (parsed.protocol !== 'engram-sync:' || parsed.host !== 'pair') return null;
    const serverURL = parsed.searchParams.get('url');
    const token = parsed.searchParams.get('token');
    if (!serverURL || !token) return null;
    const httpURL = new URL(serverURL);
    if (httpURL.protocol !== 'http:' && httpURL.protocol !== 'https:') return null;
    return { serverURL: normalizeServerURL(serverURL), token: token.trim() };
  } catch {
    return null;
  }
}

function readJSON<T>(key: string): T | null {
  try {
    const raw = storage.getItemSync(key);
    return raw ? (JSON.parse(raw) as T) : null;
  } catch {
    return null;
  }
}

function writeJSON(key: string, value: unknown): void {
  try {
    storage.setItemSync(key, JSON.stringify(value));
  } catch {
    // Ignore storage write errors on quota/web restrictions.
  }
}

const SyncContext = createContext<SyncContextValue | null>(null);

export function SyncProvider({ children }: { children: React.ReactNode }) {
  const [config, setConfig] = useState<PairingConfig | null>(() => readConfig());
  const [snapshot, setSnapshot] = useState<CachedSnapshot>(() => {
    const cached = readJSON<{ feeds?: Feed[]; articles?: WireFeedArticle[]; syncedAt?: string }>(CACHE_KEY);
    if (!cached) return { feeds: [], articles: [], syncedAt: '' };
    return {
      feeds: cached.feeds ?? [],
      articles: (cached.articles ?? []).map(normalizeArticle),
      syncedAt: cached.syncedAt ?? '',
    };
  });
  const [pendingKeys, setPendingKeys] = useState<string[]>(() => readJSON<string[]>(PENDING_KEY) ?? []);
  const [keptReadKeys, setKeptReadKeys] = useState<Set<string>>(() => new Set());
  const [isSyncing, setIsSyncing] = useState(false);
  const [lastError, setLastError] = useState<string | null>(null);

  const pendingRef = useRef<string[]>(pendingKeys);
  pendingRef.current = pendingKeys;

  const snapshotRef = useRef<CachedSnapshot>(snapshot);
  snapshotRef.current = snapshot;

  const configRef = useRef<PairingConfig | null>(config);
  configRef.current = config;

  const syncingRef = useRef(false);
  const flushChainRef = useRef<Promise<void>>(Promise.resolve());
  const markedDuringFetchRef = useRef<Set<string> | null>(null);

  const flushPendingReads = useCallback(async (target: PairingConfig): Promise<void> => {
    const run = async () => {
      const keys = pendingRef.current;
      if (keys.length === 0) return;

      const resp = await fetchWithTimeout(`${target.serverURL}/api/reads`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${target.token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ keys }),
      });
      if (!resp.ok) {
        throw new Error(`POST /api/reads failed (HTTP ${resp.status})`);
      }
      const sentSet = new Set(keys);
      const remaining = pendingRef.current.filter((k) => !sentSet.has(k));
      pendingRef.current = remaining;
      setPendingKeys(remaining);
      writeJSON(PENDING_KEY, remaining);
    };
    const next = flushChainRef.current.catch(() => undefined).then(run);
    flushChainRef.current = next;
    await next;
  }, []);

  const pingServer = useCallback(async (candidate: PairingConfig): Promise<boolean> => {
    try {
      const resp = await fetchWithTimeout(`${normalizeServerURL(candidate.serverURL)}/api/ping`, {
        headers: { Authorization: `Bearer ${candidate.token}` },
      });
      return resp.ok;
    } catch {
      return false;
    }
  }, []);

  const syncNow = useCallback(
    async (overrideConfig?: PairingConfig): Promise<boolean> => {
      if (syncingRef.current) return false;
      const target = overrideConfig ?? configRef.current;
      if (!target || !target.serverURL || !target.token) {
        setLastError('サーバーが未設定です');
        return false;
      }
      syncingRef.current = true;
      setIsSyncing(true);
      setLastError(null);
      try {
        await flushPendingReads(target);
        const markedDuringFetch = new Set<string>();
        markedDuringFetchRef.current = markedDuringFetch;
        const resp = await fetchWithTimeout(`${target.serverURL}/api/feeds`, {
          headers: { Authorization: `Bearer ${target.token}` },
        });
        if (!resp.ok) {
          throw new Error(`GET /api/feeds failed (HTTP ${resp.status})`);
        }
        const data = (await resp.json()) as { feeds: Feed[]; articles: WireFeedArticle[] };
        const pendingSet = new Set(pendingRef.current);
        const nowISO = new Date().toISOString();
        const mergedArticles = data.articles.map((raw) => {
          const a = normalizeArticle(raw);
          const key = articleKey(a);
          if (!a.readAt && (pendingSet.has(key) || markedDuringFetch.has(key))) {
            return { ...a, readAt: nowISO };
          }
          return a;
        });
        const nextSnapshot: CachedSnapshot = {
          feeds: data.feeds,
          articles: mergedArticles,
          syncedAt: new Date().toISOString(),
        };
        snapshotRef.current = nextSnapshot;
        setSnapshot(nextSnapshot);
        setKeptReadKeys(new Set());
        writeJSON(CACHE_KEY, nextSnapshot);
        return true;
      } catch (error) {
        setLastError(error instanceof Error ? error.message : String(error));
        return false;
      } finally {
        markedDuringFetchRef.current = null;
        syncingRef.current = false;
        setIsSyncing(false);
      }
    },
    [flushPendingReads]
  );

  const saveConfig = useCallback((next: PairingConfig) => {
    const clean = {
      serverURL: normalizeServerURL(next.serverURL),
      token: next.token.trim(),
    };
    setConfig(clean);
    configRef.current = clean;
    writeJSON(CONFIG_KEY, { serverURL: clean.serverURL });
    setSecretSync(TOKEN_KEY, clean.token);
  }, []);

  const clearConfig = useCallback(() => {
    setConfig(null);
    configRef.current = null;
    storage.setItemSync(CONFIG_KEY, '');
    setSecretSync(TOKEN_KEY, '');
  }, []);

  const markReadBatch = useCallback(
    (targets: FeedArticle[], options?: { keepInList?: boolean }) => {
      const keepInList = options?.keepInList ?? true;
      const unreadKeys = new Set<string>();
      for (const article of targets) {
        const key = articleKey(article);
        markedDuringFetchRef.current?.add(key);
        if (!isArticleRead(article)) {
          unreadKeys.add(key);
        }
      }
      if (unreadKeys.size > 0) {
        const nowISO = new Date().toISOString();
        const nextSnapshot: CachedSnapshot = {
          ...snapshotRef.current,
          articles: snapshotRef.current.articles.map((a) =>
            unreadKeys.has(articleKey(a)) && !isArticleRead(a) ? { ...a, readAt: nowISO } : a
          ),
        };
        snapshotRef.current = nextSnapshot;
        setSnapshot(nextSnapshot);
        writeJSON(CACHE_KEY, nextSnapshot);

        if (keepInList) {
          setKeptReadKeys((prev) => {
            const next = new Set(prev);
            for (const key of unreadKeys) next.add(key);
            return next;
          });
        }

        const existing = new Set(pendingRef.current);
        const added: string[] = [];
        for (const key of unreadKeys) {
          if (!existing.has(key)) {
            added.push(key);
          }
        }
        if (added.length > 0) {
          const nextPending = [...pendingRef.current, ...added];
          pendingRef.current = nextPending;
          setPendingKeys(nextPending);
          writeJSON(PENDING_KEY, nextPending);
        }
      }
      if (configRef.current && pendingRef.current.length > 0) {
        void flushPendingReads(configRef.current).catch(() => {
          // Keep queued keys until next foreground/manual sync.
        });
      }
    },
    [flushPendingReads]
  );

  const markRead = useCallback(
    (article: FeedArticle) => {
      markReadBatch([article], { keepInList: true });
    },
    [markReadBatch]
  );

  useEffect(() => {
    if (configRef.current) {
      void syncNow();
    }
    let previous = AppState.currentState;
    const sub = AppState.addEventListener('change', (state) => {
      if (state === 'active' && (previous === 'background' || previous === 'inactive') && configRef.current) {
        void syncNow();
      }
      previous = state;
    });
    return () => sub.remove();
  }, [syncNow]);

  const value = useMemo<SyncContextValue>(
    () => ({
      config,
      feeds: snapshot.feeds,
      articles: snapshot.articles,
      keptReadKeys,
      pendingReadCount: pendingKeys.length,
      syncedAt: snapshot.syncedAt || null,
      isSyncing,
      lastError,
      saveConfig,
      clearConfig,
      syncNow,
      pingServer,
      markRead,
      markReadBatch,
      articleKey,
    }),
    [config, snapshot, keptReadKeys, pendingKeys.length, isSyncing, lastError, saveConfig, clearConfig, syncNow, pingServer, markRead, markReadBatch]
  );

  return <SyncContext.Provider value={value}>{children}</SyncContext.Provider>;
}

export function useSync(): SyncContextValue {
  const ctx = useContext(SyncContext);
  if (!ctx) throw new Error('useSync must be used inside SyncProvider');
  return ctx;
}
