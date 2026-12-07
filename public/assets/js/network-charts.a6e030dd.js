// network-charts.js — fills the data-field placeholders of the network page from a
// peers document. Calculations live in network-stats.js; words come from `t`.
import {
  FEE_BUCKET_KEYS, STAKE_BUCKET_KEYS, feeBucket, stakeBucket,
  countTotalValidators, tallyBuckets, findOwnValidator, bucketSharePct,
} from "./network-stats.d2b13430.js";
import { formatMetal } from "./format.4485b4bb.js";

const JST_OFFSET_MS = 9 * 3600 * 1000;
const OWN_ATTRIBUTE = "data-own";

function fieldNodes(root, field) {
  return root.querySelectorAll(`[data-field="${field}"]`);
}

function setText(root, field, text) {
  for (const node of fieldNodes(root, field)) node.textContent = text;
}

function markOwn(root, field, isOwn) {
  for (const node of fieldNodes(root, field)) {
    if (isOwn) node.setAttribute(OWN_ATTRIBUTE, "true"); else node.removeAttribute(OWN_ATTRIBUTE);
  }
}

function formatJst(isoUtc) {
  const ms = Date.parse(isoUtc);
  if (!Number.isFinite(ms)) return String(isoUtc);
  return new Date(ms + JST_OFFSET_MS).toISOString().replace("T", " ").slice(0, 16) + " JST";
}

function renderBucketCounts(root, counts, keys, total, { lang, t }) {
  for (const key of keys) {
    const pct = bucketSharePct(counts[key], total).toFixed(1);
    setText(root, key, t("network.bucketCount", lang, { count: counts[key], pct }));
  }
}

function renderOwnRow(root, ownRow, { lang, t }) {
  const feeKey = feeBucket(ownRow.delegation_fee_pct);
  const stakeKey = stakeBucket(ownRow.self_stake_metal);
  const none = t("network.bucket.none", lang);
  setText(root, "self_nodeId", ownRow.node_id || "—");
  setText(root, "self_fee", ownRow.delegation_fee_pct != null ? `${ownRow.delegation_fee_pct}%` : "—");
  setText(root, "self_stake", formatMetal(ownRow.self_stake_metal, lang));
  setText(root, "self_feeBucket", feeKey ? t(`network.feeBucket.${feeKey}`, lang) : none);
  setText(root, "self_stakeBucket", stakeKey ? t(`network.stakeBucket.${stakeKey}`, lang) : none);
  for (const key of FEE_BUCKET_KEYS) markOwn(root, key, key === feeKey);
  for (const key of STAKE_BUCKET_KEYS) markOwn(root, key, key === stakeKey);
}

export function renderNetworkCharts(root, peersDoc, { lang, ownNodeId, t }) {
  const validators = Array.isArray(peersDoc.validators) ? peersDoc.validators : [];
  const total = countTotalValidators(peersDoc);
  const { fee, stake } = tallyBuckets(validators);
  if (peersDoc.generated_at) setText(root, "generatedAt", formatJst(peersDoc.generated_at));
  setText(root, "totalValidators", String(total));
  renderBucketCounts(root, fee, FEE_BUCKET_KEYS, total, { lang, t });
  renderBucketCounts(root, stake, STAKE_BUCKET_KEYS, total, { lang, t });
  const ownRow = findOwnValidator(validators, ownNodeId ?? peersDoc.own_node_id);
  if (ownRow) {
    renderOwnRow(root, ownRow, { lang, t });
    return;
  }
  for (const key of [...FEE_BUCKET_KEYS, ...STAKE_BUCKET_KEYS]) markOwn(root, key, false);
  setText(root, "self_nodeId", t("network.own.notFound", lang));
}
