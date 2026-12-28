import { SavedArticleList } from '@/components/SavedArticleList';
import { useSync } from '@/lib/sync';

export default function ReadLaterScreen() {
  const { tomes } = useSync();
  return <SavedArticleList tome={tomes.find((t) => t.isReadLater)} />;
}
