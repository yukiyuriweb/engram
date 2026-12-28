import { Stack, useLocalSearchParams } from 'expo-router';
import { SavedArticleList } from '@/components/SavedArticleList';
import { useSync } from '@/lib/sync';

export default function TomeScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { tomes } = useSync();
  const tome = tomes.find((t) => t.id === id);
  return (
    <>
      <Stack.Screen options={{ title: tome?.title ?? 'Tome' }} />
      <SavedArticleList tome={tome} />
    </>
  );
}
