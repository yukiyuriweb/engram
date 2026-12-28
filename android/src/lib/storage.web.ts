export default {
  getItemSync(key: string): string | null {
    return typeof window === 'undefined' ? null : window.localStorage.getItem(`engram:${key}`);
  },

  setItemSync(key: string, value: string): void {
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(`engram:${key}`, value);
    }
  },
};
