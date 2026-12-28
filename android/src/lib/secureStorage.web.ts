export function getSecretSync(key: string): string | null {
  return typeof window === 'undefined' ? null : window.localStorage.getItem(`engram-secret:${key}`);
}

export function setSecretSync(key: string, value: string): void {
  if (typeof window === 'undefined') return;
  if (value) {
    window.localStorage.setItem(`engram-secret:${key}`, value);
  } else {
    window.localStorage.removeItem(`engram-secret:${key}`);
  }
}
