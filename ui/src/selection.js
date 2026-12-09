// Hierarchy site > rack > host. NO_RACK stands for hosts without a rack.
export const NO_RACK = '(no rack)';

const rackOf = (placement, host) => placement[host]?.rack || '';
const inRack = (placement, host, rack) => (rack === NO_RACK ? !rackOf(placement, host) : rackOf(placement, host) === rack);

export function selectHost(selection, host, placement = {}) {
  const place = host ? placement[host] || {} : {};
  return { ...selection, host, rack: host ? place.rack || (place.site ? NO_RACK : '') : selection.rack, site: host ? place.site || '' : selection.site };
}

export function selectRack(selection, rack, placement = {}) {
  const site = rack && rack !== NO_RACK ? placement[rack]?.site || '' : selection.site;
  const host = selection.host && (!rack || inRack(placement, selection.host, rack)) ? selection.host : '';
  return { ...selection, rack, site, host };
}

export function selectSite(selection, site, placement = {}) {
  const inSite = (id) => !site || placement[id]?.site === site;
  const rack = selection.rack && (selection.rack === NO_RACK || inSite(selection.rack)) ? selection.rack : '';
  const host = selection.host && inSite(selection.host) ? selection.host : '';
  return { ...selection, site, rack, host };
}

// Host ids that match the current site and rack choice.
export function hostsIn(selection, hostIds, placement = {}) {
  return hostIds.filter((h) => (!selection.site || placement[h]?.site === selection.site) && (!selection.rack || inRack(placement, h, selection.rack)));
}

// Entity ids in scope: the host's, else the union over the hosts of the selected rack/site, else null (all).
export function scopeIds(selection, hostIds, derived) {
  if (selection.host) return new Set(derived?.on_host?.[selection.host] || []);
  if (!selection.rack && !selection.site) return null;
  const ids = new Set();
  for (const h of hostsIn(selection, hostIds, derived?.placement)) for (const id of derived?.on_host?.[h] || []) ids.add(id);
  return ids;
}
