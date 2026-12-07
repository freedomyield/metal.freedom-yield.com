// network-stats.js — pure calculations moved unchanged from
// the old network.js (retired 2026-12-07) (feeBucket, stakeBucket, the tally loop, the
// bucket share). No DOM, no fetch. Display strings stay with the caller.

export const FEE_BUCKET_KEYS = ["fee_2", "fee_2_5", "fee_5_10", "fee_10p"];
export const STAKE_BUCKET_KEYS = ["stake_2_10k", "stake_10_100k", "stake_100k_1m", "stake_1m_plus"];

// Exact 2.0% (protocol floor), >2 to <=5, >5 to <=10, >10. Anything else is null.
export function feeBucket(feePct) {
	if (feePct == null || !isFinite(feePct)) return null;
	const p = Number(feePct);
	if (p === 2 || Math.abs(p - 2) < 0.01) return "fee_2";
	if (p > 2 && p <= 5) return "fee_2_5";
	if (p > 5 && p <= 10) return "fee_5_10";
	if (p > 10) return "fee_10p";
	return null;
}

// Self-stake buckets in METAL. Anything non-finite is null.
export function stakeBucket(selfStakeMetal) {
	if (selfStakeMetal == null || !isFinite(selfStakeMetal)) return null;
	const s = Number(selfStakeMetal);
	if (s < 10000) return "stake_2_10k";
	if (s < 100000) return "stake_10_100k";
	if (s < 1000000) return "stake_100k_1m";
	return "stake_1m_plus";
}

// Total shown on the page: summary.active_count when truthy, else the row count.
export function countTotalValidators(peers) {
	const validators = Array.isArray(peers.validators) ? peers.validators : [];
	return (peers.summary && peers.summary.active_count) || validators.length;
}

// Tally validators into fee and stake buckets; rows that fit no bucket go to `other`.
export function tallyBuckets(validators) {
	const fee = { fee_2: 0, fee_2_5: 0, fee_5_10: 0, fee_10p: 0, other: 0 };
	const stake = { stake_2_10k: 0, stake_10_100k: 0, stake_100k_1m: 0, stake_1m_plus: 0, other: 0 };
	for (const v of validators) {
		const fb = feeBucket(v.delegation_fee_pct);
		if (fb && fee[fb] != null) fee[fb]++; else fee.other++;
		const sb = stakeBucket(v.self_stake_metal);
		if (sb && stake[sb] != null) stake[sb]++; else stake.other++;
	}
	return { fee, stake };
}

// The row for our own node: the last row flagged is_self or matching own_node_id.
export function findOwnValidator(validators, ownNodeId) {
	let ownRow = null;
	for (const v of validators) {
		if (v.is_self || (ownNodeId && v.node_id === ownNodeId)) ownRow = v;
	}
	return ownRow;
}

// Share of a bucket in percent; 0 when the total is not positive.
export function bucketSharePct(count, total) {
	return total > 0 ? (count / total * 100) : 0;
}
