import { useRouter, useTheme } from 'expo-router';
import { useMemo } from 'react';
import { FlatList, Pressable, RefreshControl, StyleSheet, Text, View } from 'react-native';
import { EmptyState } from '@/components/EmptyState';
import { SavedArticle, Tome, useSync } from '@/lib/sync';

function siteName(article: SavedArticle): string {
  if (article.site) return article.site;
  try {
    return new URL(article.url).hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

function formatDate(iso: string): string {
  const date = new Date(iso);
  return Number.isNaN(date.getTime()) ? '' : `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`;
}

/** The articles of one Tome, in the Tome's own order. */
export function SavedArticleList({ tome }: { tome: Tome | undefined }) {
  const { colors } = useTheme();
  const router = useRouter();
  const { config, savedArticles, isSyncing, lastError, syncNow } = useSync();

  const articles = useMemo(() => {
    const byID = new Map(savedArticles.map((a) => [a.id, a]));
    return (tome?.articleIDs ?? []).flatMap((id) => byID.get(id) ?? []);
  }, [tome, savedArticles]);

  return (
    <FlatList
      style={{ backgroundColor: colors.background }}
      contentContainerStyle={articles.length === 0 ? styles.emptyContent : undefined}
      data={articles}
      keyExtractor={(item, index) => `${index}:${item.id}`}
      refreshControl={<RefreshControl refreshing={isSyncing} onRefresh={() => void syncNow()} />}
      ListHeaderComponent={lastError ? <Text style={styles.errorText}>{lastError}</Text> : undefined}
      ListEmptyComponent={
        config ? (
          <EmptyState title="記事はありません" body="下に引っ張ると Mac と同期します。" />
        ) : (
          <EmptyState title="Mac と接続されていません" body="設定タブで Mac と接続してください。" />
        )
      }
      renderItem={({ item }) => (
        <Pressable
          onPress={() => router.push({ pathname: '/article/[id]', params: { id: item.id } })}
          style={({ pressed }) => [
            styles.row,
            { backgroundColor: pressed ? colors.border : colors.card, borderColor: colors.border },
          ]}
        >
          <Text numberOfLines={2} style={[styles.title, { color: colors.text }]}>
            {item.title || item.url}
          </Text>
          <View style={styles.metaRow}>
            <Text numberOfLines={1} style={[styles.meta, { color: colors.text }]}>{siteName(item)}</Text>
            <Text style={[styles.meta, { color: colors.text }]}>{formatDate(item.saved)}</Text>
          </View>
        </Pressable>
      )}
    />
  );
}

const styles = StyleSheet.create({
  emptyContent: { flexGrow: 1 },
  errorText: { fontSize: 13, color: '#d93025', paddingHorizontal: 14, paddingVertical: 8 },
  row: { paddingHorizontal: 14, paddingVertical: 12, borderBottomWidth: StyleSheet.hairlineWidth, gap: 4 },
  title: { fontSize: 16, fontWeight: '600', lineHeight: 22 },
  metaRow: { flexDirection: 'row', justifyContent: 'space-between', gap: 8 },
  meta: { fontSize: 12, opacity: 0.65, flexShrink: 1 },
});
