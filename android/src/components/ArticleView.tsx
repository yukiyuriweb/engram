import * as Linking from 'expo-linking';
import { useTheme } from 'expo-router';
import { WebView } from 'react-native-webview';

// YouTube rejects embeds without an HTTPS referrer (Error 153).
const BASE_URL = 'https://engram.local/';
const EMBED_URL = /^https:\/\/(?:www\.youtube-nocookie\.com\/embed\/|platform\.twitter\.com\/)/;

export function ArticleView({ html }: { html: string }) {
  const { colors } = useTheme();
  return (
    <WebView
      source={{ html, baseUrl: BASE_URL }}
      style={{ flex: 1, backgroundColor: colors.background }}
      originWhitelist={['*']}
      setSupportMultipleWindows={false}
      allowsFullscreenVideo
      onShouldStartLoadWithRequest={({ url }) => {
        // Android also asks about iframes and always reports them as the top frame, so match embeds by URL.
        if (url.startsWith(BASE_URL) || url.startsWith('about:') || EMBED_URL.test(url)) return true;
        if (/^https?:/i.test(url)) void Linking.openURL(url).catch(() => undefined);
        return false;
      }}
    />
  );
}
