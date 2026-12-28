import * as SecureStore from 'expo-secure-store';

export function getSecretSync(key: string): string | null {
  try {
    return SecureStore.getItem(key);
  } catch {
    return null;
  }
}

export function setSecretSync(key: string, value: string): boolean {
  try {
    if (value) {
      SecureStore.setItem(key, value);
    } else {
      void SecureStore.deleteItemAsync(key).catch(() => {});
    }
    return true;
  } catch {
    return false;
  }
}
