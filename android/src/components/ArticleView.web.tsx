export function ArticleView({ html }: { html: string }) {
  return (
    <iframe
      title="article"
      srcDoc={html}
      sandbox="allow-scripts allow-popups"
      style={{ flex: 1, width: '100%', border: 0 }}
    />
  );
}
