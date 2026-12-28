import { useTheme } from 'expo-router';
import { useMemo } from 'react';
import { FlatList, RefreshControl, StyleSheet, Text, View } from 'react-native';
import { isArticleRead, useSync } from '@/lib/sync';

export default function FeedsScreen() {
  const { colors } = useTheme();
  const { feeds, articles, isSyncing, lastError, syncNow } = useSync();

  const unreadByFeed = useMemo(() => {
    const counts = new Map<string, number>();
    for (const a of articles) {
      if (!isArticleRead(a)) {
        counts.set(a.feed, (counts.get(a.feed) ?? 0) + 1);
      }
    }
    return counts;
  }, [articles]);

  const sortedFeeds = useMemo(() => {
    return [...feeds].sort((a, b) => a.title.localeCompare(b.title, 'ja'));
  }, [feeds]);

  return (
    <FlatList
      style={{ backgroundColor: colors.background }}
      data={sortedFeeds}
      keyExtractor={(item) => item.url}
      refreshControl={<RefreshControl refreshing={isSyncing} onRefresh={() => void syncNow()} />}
      ListHeaderComponent={
        lastError ? (
          <View style={styles.errorWrap}>
            <Text style={styles.errorText}>{lastError}</Text>
          </View>
        ) : undefined
      }
      ListEmptyComponent={
        <View style={styles.empty}>
          <Text style={[styles.emptyTitle, { color: colors.text }]}>フィードがありません</Text>
          <Text style={[styles.emptyBody, { color: colors.text }]}>設定タブで Mac と接続して同期してください。</Text>
        </View>
      }
      renderItem={({ item }) => {
        const unread = unreadByFeed.get(item.url) ?? 0;
        return (
          <View style={[styles.row, { backgroundColor: colors.card, borderColor: colors.border }]}>
            <Text numberOfLines={1} style={[styles.title, { color: colors.text }]}>
              {item.title}
            </Text>
            {unread > 0 && (
              <View style={styles.badge}>
                <Text style={styles.badgeText}>{unread}</Text>
              </View>
            )}
          </View>
        );
      }}
    />
  );
}

const styles = StyleSheet.create({
  empty: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: 32, gap: 8 },
  emptyTitle: { fontSize: 17, fontWeight: '700' },
  emptyBody: { fontSize: 14, opacity: 0.7, textAlign: 'center' },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingVertical: 14,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 12,
  },
  title: { fontSize: 16, flex: 1 },
  badge: {
    backgroundColor: '#9E2A3B',
    borderRadius: 10,
    paddingHorizontal: 8,
    paddingVertical: 2,
    minWidth: 24,
    alignItems: 'center',
  },
  badgeText: { color: '#fff', fontSize: 12, fontWeight: '700' },
  errorWrap: { paddingHorizontal: 14, paddingVertical: 8 },
  errorText: { fontSize: 13, color: '#d93025' },
});
