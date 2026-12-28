import { Modal, Pressable, StyleSheet, Text, View } from 'react-native';

interface QRScannerModalProps {
  visible: boolean;
  onScan: (raw: string) => void;
  onClose: () => void;
}

export function QRScannerModal({ visible, onClose }: QRScannerModalProps) {
  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onClose}>
      <View style={styles.backdrop}>
        <View style={styles.card}>
          <Text style={styles.title}>QR スキャンは Android 版で利用できます</Text>
          <Text style={styles.body}>Web プレビューではペアリング URL またはホスト・トークンを直接入力してください。</Text>
          <Pressable style={styles.button} onPress={onClose}>
            <Text style={styles.buttonText}>閉じる</Text>
          </Pressable>
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.5)', alignItems: 'center', justifyContent: 'center', padding: 24 },
  card: { backgroundColor: '#fff', borderRadius: 12, padding: 20, gap: 12, maxWidth: 360 },
  title: { fontSize: 16, fontWeight: '700' },
  body: { fontSize: 14, color: '#555' },
  button: { alignSelf: 'flex-end', backgroundColor: '#6E1926', paddingHorizontal: 16, paddingVertical: 8, borderRadius: 8 },
  buttonText: { color: '#fff', fontWeight: '600' },
});
