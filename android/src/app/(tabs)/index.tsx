import * as Linking from 'expo-linking';
import { useTheme } from 'expo-router';
import { useCallback, useEffect, useMemo, useRef } from 'react';
import { Alert, FlatList, Pressable, RefreshControl, StyleSheet, Text, View } from 'react-native';
import { FeedArticle, isArticleRead, useSync } from '@/lib/sync';

function formatShortDate(iso: string): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  return `${date.getMonth() + 1}/${date.getDate()} ${date.getHours()}:${String(date.getMinutes()).padStart(2, '0')}`;
}

export default function ArticlesScreen() {
  const { colors } = useTheme();
  const {
    config,
    feeds,
    articles,
    keptReadKeys,
    pendingReadCount,
    syncedAt,
    isSyncing,
    lastError,
    syncNow,
    markRead,
    markReadBatch,
    articleKey,
  } = useSync();

  const feedTitleByURL = useMemo(() => {
    const map = new Map<string, string>();
    for (const f of feeds) map.set(f.url, f.title);
    return map;
  }, [feeds]);

  // Match Mac default: unread (plus rows read during this view), oldest first.
  const visibleArticles = useMemo(() => {
    return articles
      .filter((a) => !isArticleRead(a) || keptReadKeys.has(articleKey(a)))
      .sort((a, b) => new Date(a.date).getTime() - new Date(b.date).getTime());
  }, [articles, keptReadKeys, articleKey]);

  const visibleArticlesRef = useRef<FeedArticle[]>(visibleArticles);
  visibleArticlesRef.current = visibleArticles;

  const markReadBatchRef = useRef(markReadBatch);
  markReadBatchRef.current = markReadBatch;

  const articleKeyRef = useRef(articleKey);
  articleKeyRef.current = articleKey;

  const currentFirstIndexRef = useRef(0);
  const scrollStartIndexRef = useRef<number | null>(null);
  const scrolledPastKeysRef = useRef<Set<string>>(new Set());
  const scrollSettleTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const scrollEndGraceTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const resetScrollTracking = useCallback(() => {
    scrollStartIndexRef.current = null;
    scrolledPastKeysRef.current.clear();
    if (scrollSettleTimerRef.current) {
      clearTimeout(scrollSettleTimerRef.current);
      scrollSettleTimerRef.current = null;
    }
    if (scrollEndGraceTimerRef.current) {
      clearTimeout(scrollEndGraceTimerRef.current);
      scrollEndGraceTimerRef.current = null;
    }
  }, []);

  const scheduleScrollStartClear = useCallback(() => {
    if (scrollEndGraceTimerRef.current) {
      clearTimeout(scrollEndGraceTimerRef.current);
    }
    scrollEndGraceTimerRef.current = setTimeout(() => {
      scrollEndGraceTimerRef.current = null;
      scrollStartIndexRef.current = null;
    }, 250);
  }, []);

  useEffect(() => {
    resetScrollTracking();
  }, [syncedAt, resetScrollTracking]);

  useEffect(() => {
    return () => {
      if (scrollSettleTimerRef.current) {
        clearTimeout(scrollSettleTimerRef.current);
      }
      if (scrollEndGraceTimerRef.current) {
        clearTimeout(scrollEndGraceTimerRef.current);
      }
    };
  }, []);

  const viewabilityConfig = useRef({ itemVisiblePercentThreshold: 1 }).current;

  const onViewableItemsChanged = useRef(
    ({ viewableItems }: { viewableItems: Array<{ index?: number | null }> }) => {
      let firstVisible: number | null = null;
      for (const token of viewableItems) {
        if (token.index != null && (firstVisible === null || token.index < firstVisible)) {
          firstVisible = token.index;
        }
      }
      if (firstVisible === null) return;
      currentFirstIndexRef.current = firstVisible;

      const start = scrollStartIndexRef.current;
      if (start === null || firstVisible <= start) return;

      const list = visibleArticlesRef.current;
      const limit = Math.min(firstVisible, list.length);
      for (let i = start; i < limit; i += 1) {
        const item = list[i];
        if (item && !isArticleRead(item)) {
          scrolledPastKeysRef.current.add(articleKeyRef.current(item));
        }
      }
      if (scrolledPastKeysRef.current.size === 0) return;

      if (scrollSettleTimerRef.current) {
        clearTimeout(scrollSettleTimerRef.current);
      }
      scrollSettleTimerRef.current = setTimeout(() => {
        scrollSettleTimerRef.current = null;
        const keys = scrolledPastKeysRef.current;
        if (keys.size === 0) return;
        const toMark = visibleArticlesRef.current.filter((a) => !isArticleRead(a) && keys.has(articleKeyRef.current(a)));
        keys.clear();
        if (toMark.length > 0) {
          markReadBatchRef.current(toMark, { keepInList: true });
        }
      }, 400);
    }
  ).current;

  const handleRefresh = useCallback(() => {
    resetScrollTracking();
    void syncNow();
  }, [resetScrollTracking, syncNow]);

  const openArticle = (item: FeedArticle) => {
    try {
      const parsed = new URL(item.link);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        Alert.alert('リンクを開けませんでした', 'http / https 以外の URL には対応していません。');
        return;
      }
    } catch {
      Alert.alert('リンクを開けませんでした', '記事の URL が不正です。');
      return;
    }
    markRead(item);
    void Linking.openURL(item.link).catch(() => {
      Alert.alert('リンクを開けませんでした', item.link);
    });
  };

  if (!config) {
    return (
      <View style={[styles.empty, { backgroundColor: colors.background }]}>
        <Text style={[styles.emptyTitle, { color: colors.text }]}>Mac と接続されていません</Text>
        <Text style={[styles.emptyBody, { color: colors.text }]}>
          設定タブで Mac の QR コードを読み取るか、Tailscale URL とトークンを入力してください。
        </Text>
      </View>
    );
  }

  return (
    <FlatList
      style={{ backgroundColor: colors.background }}
      data={visibleArticles}
      keyExtractor={(item) => articleKey(item)}
      refreshControl={<RefreshControl refreshing={isSyncing} onRefresh={handleRefresh} />}
      onScrollBeginDrag={() => {
        if (scrollEndGraceTimerRef.current) {
          clearTimeout(scrollEndGraceTimerRef.current);
          scrollEndGraceTimerRef.current = null;
        }
        scrollStartIndexRef.current = currentFirstIndexRef.current;
      }}
      onScrollEndDrag={(event) => {
        if ((event.nativeEvent.velocity?.y ?? 0) === 0) {
          scheduleScrollStartClear();
        }
      }}
      onMomentumScrollEnd={() => {
        scheduleScrollStartClear();
      }}
      viewabilityConfig={viewabilityConfig}
      onViewableItemsChanged={onViewableItemsChanged}
      ListHeaderComponent={
        pendingReadCount > 0 || lastError ? (
          <View style={styles.bannerWrap}>
            {pendingReadCount > 0 && (
              <Text style={[styles.bannerText, { color: colors.text }]}>
                未送信の既読が {pendingReadCount} 件あります（引っ張って同期）
              </Text>
            )}
            {lastError && <Text style={styles.errorText}>{lastError}</Text>}
          </View>
        ) : undefined
      }
      ListEmptyComponent={
        <View style={styles.empty}>
          <Text style={[styles.emptyTitle, { color: colors.text }]}>未読記事はありません</Text>
          <Text style={[styles.emptyBody, { color: colors.text }]}>下に引っ張ると Mac と同期します。</Text>
        </View>
      }
      renderItem={({ item }) => (
        <Pressable
          onPress={() => openArticle(item)}
          style={({ pressed }) => [
            styles.row,
            {
              backgroundColor: pressed ? colors.border : colors.card,
              borderColor: colors.border,
              opacity: isArticleRead(item) ? 0.5 : 1,
            },
          ]}
        >
          <Text numberOfLines={2} style={[styles.title, { color: colors.text }]}>
            {item.title || item.link}
          </Text>
          <View style={styles.metaRow}>
            <Text numberOfLines={1} style={[styles.meta, { color: colors.text }]}>
              {feedTitleByURL.get(item.feed) ?? item.feed}
            </Text>
            <Text style={[styles.meta, { color: colors.text }]}>{formatShortDate(item.date)}</Text>
          </View>
          {item.excerpt ? (
            <Text numberOfLines={2} style={[styles.excerpt, { color: colors.text }]}>
              {item.excerpt}
            </Text>
          ) : undefined}
        </Pressable>
      )}
    />
  );
}

const styles = StyleSheet.create({
  empty: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: 32, gap: 8 },
  emptyTitle: { fontSize: 17, fontWeight: '700', textAlign: 'center' },
  emptyBody: { fontSize: 14, opacity: 0.7, textAlign: 'center', lineHeight: 20 },
  bannerWrap: { paddingHorizontal: 14, paddingVertical: 8, gap: 4 },
  bannerText: { fontSize: 13, opacity: 0.8 },
  errorText: { fontSize: 13, color: '#d93025' },
  row: { paddingHorizontal: 14, paddingVertical: 12, borderBottomWidth: StyleSheet.hairlineWidth, gap: 4 },
  title: { fontSize: 16, fontWeight: '600', lineHeight: 22 },
  metaRow: { flexDirection: 'row', justifyContent: 'space-between', gap: 8 },
  meta: { fontSize: 12, opacity: 0.65, flexShrink: 1 },
  excerpt: { fontSize: 13, opacity: 0.75, lineHeight: 18 },
});
