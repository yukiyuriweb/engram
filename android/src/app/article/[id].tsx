import Ionicons from '@expo/vector-icons/Ionicons';
import * as Linking from 'expo-linking';
import { Stack, useLocalSearchParams, useTheme } from 'expo-router';
import { useEffect, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, View } from 'react-native';
import { ArticleView } from '@/components/ArticleView';
import { EmptyState } from '@/components/EmptyState';
import { useSync } from '@/lib/sync';

export default function ArticleScreen() {
  const { colors } = useTheme();
  const { id } = useLocalSearchParams<{ id: string }>();
  const { savedArticles, loadArticleHTML } = useSync();
  // Keep the article that was opened: a sync while reading must not reload the page and lose the position.
  const [article] = useState(() => savedArticles.find((a) => a.id === id));
  const [html, setHTML] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (!article) return;
    let active = true;
    setError(null);
    loadArticleHTML(article).then(
      (loaded) => { if (active) setHTML(loaded); },
      (reason) => { if (active) setError(reason instanceof Error ? reason.message : String(reason)); }
    );
    return () => { active = false; };
  }, [article, attempt, loadArticleHTML]);

  const originalURL = article && /^https?:/i.test(article.url) ? article.url : null;

  return (
    <View style={[styles.screen, { backgroundColor: colors.background }]}>
      <Stack.Screen
        options={{
          title: article?.site ?? '',
          headerRight: originalURL ? () => (
            <Pressable accessibilityLabel="元の記事をブラウザで開く" hitSlop={12} onPress={() => void Linking.openURL(originalURL).catch(() => undefined)}>
              <Ionicons name="open-outline" size={22} color={typeof colors.text === 'string' ? colors.text : undefined} />
            </Pressable>
          ) : undefined,
        }}
      />
      {!article ? (
        <EmptyState title="記事が見つかりません" />
      ) : html ? (
        <ArticleView html={html} />
      ) : error ? (
        <>
          <EmptyState
            title="記事を読み込めませんでした"
            body={`この記事はまだ端末に保存されていません。Mac の Engram と Tailscale の接続を確認してください。\n${error}`}
          />
          <Pressable style={styles.retry} onPress={() => setAttempt((n) => n + 1)}>
            <Text style={styles.retryText}>再読み込み</Text>
          </Pressable>
        </>
      ) : (
        <ActivityIndicator style={styles.loading} size="large" />
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  loading: { flex: 1 },
  retry: { alignSelf: 'center', backgroundColor: '#6E1926', borderRadius: 10, paddingHorizontal: 24, paddingVertical: 12, marginBottom: 48 },
  retryText: { color: '#fff', fontSize: 15, fontWeight: '700' },
});
