// Hash routes: #/, #/host/<id>, #/entity/<id>.
export function parseRoute(hash) {
  const m = /^#\/(host|entity)\/(.+)$/.exec(hash || '');
  if (!m) return { name: 'home', id: '' };
  try { return { name: m[1], id: decodeURIComponent(m[2]) }; } catch { return { name: 'home', id: '' }; }
}

export const hostHref = (id) => `#/host/${encodeURIComponent(id)}`;
export const entityHref = (id) => `#/entity/${encodeURIComponent(id)}`;
