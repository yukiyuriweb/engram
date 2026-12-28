import Ionicons from '@expo/vector-icons/Ionicons';
import { useRouter, useTheme } from 'expo-router';
import { FlatList, Pressable, RefreshControl, StyleSheet, Text } from 'react-native';
import { EmptyState } from '@/components/EmptyState';
import { useSync } from '@/lib/sync';

export default function TomesScreen() {
  const { colors } = useTheme();
  const router = useRouter();
  const { config, tomes, isSyncing, lastError, syncNow } = useSync();
  const visible = tomes.filter((t) => !t.isReadLater);

  return (
    <FlatList
      style={{ backgroundColor: colors.background }}
      contentContainerStyle={visible.length === 0 ? styles.emptyContent : undefined}
      data={visible}
      keyExtractor={(item) => item.id}
      refreshControl={<RefreshControl refreshing={isSyncing} onRefresh={() => void syncNow()} />}
      ListHeaderComponent={lastError ? <Text style={styles.errorText}>{lastError}</Text> : undefined}
      ListEmptyComponent={
        config ? (
          <EmptyState title="Tome はありません" body="下に引っ張ると Mac と同期します。" />
        ) : (
          <EmptyState title="Mac と接続されていません" body="設定タブで Mac と接続してください。" />
        )
      }
      renderItem={({ item }) => (
        <Pressable
          onPress={() => router.push({ pathname: '/tome/[id]', params: { id: item.id } })}
          style={({ pressed }) => [
            styles.row,
            { backgroundColor: pressed ? colors.border : colors.card, borderColor: colors.border },
          ]}
        >
          <Text numberOfLines={2} style={[styles.title, { color: colors.text }]}>{item.title}</Text>
          <Text style={[styles.count, { color: colors.text }]}>{item.articleIDs.length}</Text>
          <Ionicons name="chevron-forward" size={16} color="#888" />
        </Pressable>
      )}
    />
  );
}

const styles = StyleSheet.create({
  emptyContent: { flexGrow: 1 },
  errorText: { fontSize: 13, color: '#d93025', paddingHorizontal: 14, paddingVertical: 8 },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: 14,
    paddingVertical: 14,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
  title: { fontSize: 16, flex: 1 },
  count: { fontSize: 14, opacity: 0.65 },
});
