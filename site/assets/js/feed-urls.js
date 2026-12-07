// 公開フィードの場所の正本（名前 → パス）。他の部品はこの名前で取る。
export const FEED_URLS = Object.freeze({
  validator: "/api/validator.json",
  uptimeRecent: "/api/uptime-recent.json",
  uptimeCycles: "/api/uptime-cycles.json",
  nodeHealthRecent: "/api/node-health-recent.json",
  anchorHistory: "/api/anchor-history.jsonl",
  peers: "/api/peers.json",
  peerGeo: "/api/peer-geo.json",
  incidents: "/api/incidents.json",
  knownOutages: "/api/known-outages.json",
  peersGini: "/api/peers-gini.json",
  feeMarket: "/api/fee-market.json",
  peersChanges: "/api/peers-changes.json",
});
