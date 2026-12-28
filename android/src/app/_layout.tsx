import { DarkTheme, DefaultTheme, Stack, ThemeProvider } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { useColorScheme } from 'react-native';
import { UpdatePrompt } from '@/components/UpdatePrompt';
import { SyncProvider } from '@/lib/sync';

export default function RootLayout() {
  const colorScheme = useColorScheme();
  return (
    <ThemeProvider value={colorScheme === 'dark' ? DarkTheme : DefaultTheme}>
      <SyncProvider>
        <UpdatePrompt />
        <Stack screenOptions={{ headerBackButtonDisplayMode: 'minimal' }}>
          <Stack.Screen name="(tabs)" options={{ headerShown: false }} />
          <Stack.Screen name="tome/[id]" />
          <Stack.Screen name="article/[id]" />
        </Stack>
        <StatusBar style="auto" />
      </SyncProvider>
    </ThemeProvider>
  );
}
