import { CameraView, useCameraPermissions } from 'expo-camera';
import { useState } from 'react';
import { Modal, Pressable, StyleSheet, Text, View } from 'react-native';

interface QRScannerModalProps {
  visible: boolean;
  onScan: (raw: string) => void;
  onClose: () => void;
}

export function QRScannerModal({ visible, onScan, onClose }: QRScannerModalProps) {
  const [permission, requestPermission] = useCameraPermissions();
  const [scanned, setScanned] = useState(false);

  return (
    <Modal visible={visible} animationType="slide" onRequestClose={onClose} onShow={() => setScanned(false)}>
      <View style={styles.container}>
        {!permission?.granted ? (
          <View style={styles.center}>
            <Text style={styles.message}>Mac の QR コードを読み取るにはカメラの許可が必要です。</Text>
            <Pressable style={styles.button} onPress={() => void requestPermission()}>
              <Text style={styles.buttonText}>カメラを許可する</Text>
            </Pressable>
          </View>
        ) : (
          <CameraView
            style={StyleSheet.absoluteFill}
            facing="back"
            barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
            onBarcodeScanned={({ data }) => {
              if (scanned) return;
              setScanned(true);
              onScan(data);
            }}
          />
        )}
        <Pressable style={styles.closeButton} onPress={onClose}>
          <Text style={styles.buttonText}>閉じる</Text>
        </Pressable>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#000' },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: 24, gap: 16 },
  message: { color: '#fff', fontSize: 16, textAlign: 'center' },
  button: { backgroundColor: '#6E1926', paddingHorizontal: 20, paddingVertical: 12, borderRadius: 10 },
  closeButton: {
    position: 'absolute',
    bottom: 40,
    alignSelf: 'center',
    backgroundColor: 'rgba(0,0,0,0.7)',
    paddingHorizontal: 24,
    paddingVertical: 12,
    borderRadius: 10,
  },
  buttonText: { color: '#fff', fontSize: 15, fontWeight: '600' },
});
