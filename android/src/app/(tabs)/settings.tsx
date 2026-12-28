import { useTheme } from 'expo-router';
import { useState } from 'react';
import { Alert, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { AppInfo } from '@/components/AppInfo';
import { QRScannerModal } from '@/components/QRScannerModal';
import { normalizeServerURL, parsePairingURL, useSync } from '@/lib/sync';

export default function SettingsScreen() {
  const { colors } = useTheme();
  const { config, pendingReadCount, syncedAt, isSyncing, lastError, saveConfig, syncNow, pingServer } = useSync();

  const [serverURL, setServerURL] = useState(config?.serverURL ?? '');
  const [token, setToken] = useState(config?.token ?? '');
  const [scannerOpen, setScannerOpen] = useState(false);
  const [isTesting, setIsTesting] = useState(false);

  const busy = isSyncing || isTesting;

  const applyPairingRaw = async (raw: string) => {
    const parsed = parsePairingURL(raw);
    if (!parsed) {
      Alert.alert('無効な QR / URL', 'engram-sync://pair 形式の QR コードを読み取ってください。');
      return;
    }
    setIsTesting(true);
    const reachable = await pingServer(parsed);
    setIsTesting(false);
    if (!reachable) {
      Alert.alert('接続できませんでした', 'URL・トークンと Tailscale の接続状態を確認してください。');
      return;
    }
    setServerURL(parsed.serverURL);
    setToken(parsed.token);
    saveConfig(parsed);
    const ok = await syncNow(parsed);
    Alert.alert(ok ? '接続しました' : '同期に失敗しました', ok ? 'Mac と同期しました。' : '接続は確認できましたが同期に失敗しました。');
  };

  const handleSaveAndSync = async () => {
    const cleanURL = normalizeServerURL(serverURL);
    const cleanToken = token.trim();
    if (!cleanURL || !cleanToken) {
      Alert.alert('入力エラー', 'サーバー URL とトークンを入力してください。');
      return;
    }
    try {
      const parsed = new URL(cleanURL);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        Alert.alert('入力エラー', 'サーバー URL は http:// または https:// で始めてください。');
        return;
      }
    } catch {
      Alert.alert('入力エラー', 'サーバー URL の形式が不正です。');
      return;
    }
    const candidate = { serverURL: cleanURL, token: cleanToken };
    setIsTesting(true);
    const reachable = await pingServer(candidate);
    setIsTesting(false);
    if (!reachable) {
      Alert.alert('接続できませんでした', 'URL・トークンと Tailscale の接続状態を確認してください。');
      return;
    }
    saveConfig(candidate);
    const ok = await syncNow(candidate);
    if (ok) {
      Alert.alert('保存しました', 'Mac と同期しました。');
    }
  };

  return (
    <ScrollView style={{ backgroundColor: colors.background }} contentContainerStyle={styles.content}>
      <Text accessibilityRole="header" style={[styles.heading, { color: colors.text }]}>
        Mac との直接同期（Tailscale）
      </Text>

      <View style={[styles.card, { backgroundColor: colors.card, borderColor: colors.border }]}>
        <Pressable style={styles.primaryButton} onPress={() => setScannerOpen(true)}>
          <Text style={styles.primaryButtonText}>QR コードを読み取る</Text>
        </Pressable>

        <Text style={[styles.label, { color: colors.text }]}>サーバー URL</Text>
        <TextInput
          style={[styles.input, { color: colors.text, borderColor: colors.border }]}
          placeholder="http://100.x.y.z:19840"
          placeholderTextColor="#888"
          autoCapitalize="none"
          autoCorrect={false}
          value={serverURL}
          onChangeText={setServerURL}
        />

        <Text style={[styles.label, { color: colors.text }]}>トークン</Text>
        <TextInput
          style={[styles.input, { color: colors.text, borderColor: colors.border }]}
          placeholder="Bearer token"
          placeholderTextColor="#888"
          autoCapitalize="none"
          autoCorrect={false}
          secureTextEntry
          value={token}
          onChangeText={setToken}
        />

        <Pressable style={styles.secondaryButton} onPress={() => void handleSaveAndSync()} disabled={busy}>
          <Text style={styles.secondaryButtonText}>{isTesting ? '接続確認中…' : isSyncing ? '同期中…' : '保存して同期'}</Text>
        </Pressable>

        <View style={styles.statusBlock}>
          <Text style={[styles.statusText, { color: colors.text }]}>
            未送信の既読: {pendingReadCount} 件
          </Text>
          <Text style={[styles.statusText, { color: colors.text }]}>
            最終同期: {syncedAt ? new Date(syncedAt).toLocaleString('ja-JP') : '—'}
          </Text>
          {lastError && <Text style={styles.errorText}>{lastError}</Text>}
        </View>
      </View>

      <AppInfo />

      <QRScannerModal
        visible={scannerOpen}
        onClose={() => setScannerOpen(false)}
        onScan={(raw) => {
          setScannerOpen(false);
          void applyPairingRaw(raw);
        }}
      />
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16, gap: 8, paddingBottom: 40 },
  heading: { fontSize: 18, fontWeight: '700' },
  card: { borderRadius: 12, borderWidth: StyleSheet.hairlineWidth, padding: 14, gap: 10 },
  label: { fontSize: 13, opacity: 0.75, marginTop: 4 },
  input: { borderWidth: StyleSheet.hairlineWidth, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 8, fontSize: 14 },
  primaryButton: { backgroundColor: '#6E1926', borderRadius: 10, paddingVertical: 12, alignItems: 'center' },
  primaryButtonText: { color: '#fff', fontSize: 15, fontWeight: '700' },
  secondaryButton: { backgroundColor: '#333', borderRadius: 10, paddingVertical: 11, alignItems: 'center', marginTop: 4 },
  secondaryButtonText: { color: '#fff', fontSize: 15, fontWeight: '600' },
  statusBlock: { marginTop: 6, gap: 4 },
  statusText: { fontSize: 13, opacity: 0.75 },
  errorText: { fontSize: 13, color: '#d93025' },
});
