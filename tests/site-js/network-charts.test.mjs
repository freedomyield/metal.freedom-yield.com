import test from "node:test";
import assert from "node:assert/strict";
import { renderNetworkCharts } from "../../site/assets/js/network-charts.js";
import { tallyBuckets, countTotalValidators, bucketSharePct, FEE_BUCKET_KEYS, STAKE_BUCKET_KEYS } from "../../site/assets/js/network-stats.js";

const fakeT = (key, lang, values = {}) => `${key}|${lang}|${JSON.stringify(values)}`;

const PEERS = {
	generated_at: "2026-12-01T00:00:00Z",
	own_node_id: "NodeID-own",
	summary: { active_count: 5 },
	validators: [
		{ node_id: "NodeID-a", delegation_fee_pct: 2, self_stake_metal: 5000 },
		{ node_id: "NodeID-own", delegation_fee_pct: 3, self_stake_metal: 50000 },
		{ node_id: "NodeID-c", delegation_fee_pct: 7, self_stake_metal: 500000 },
		{ node_id: "NodeID-d", delegation_fee_pct: 15, self_stake_metal: 2000000 },
		{ node_id: "NodeID-e", delegation_fee_pct: null, self_stake_metal: null },
	],
};

function fakeRoot() {
	const nodes = new Map();
	const get = (field) => {
		if (!nodes.has(field)) {
			const attrs = new Map();
			nodes.set(field, { textContent: "", attrs,
				setAttribute(k, v) { attrs.set(k, v); }, removeAttribute(k) { attrs.delete(k); } });
		}
		return nodes.get(field);
	};
	return { nodes, get, querySelectorAll(sel) {
		const m = /^\[data-field="(.+)"\]$/.exec(sel);
		return m ? [get(m[1])] : [];
	} };
}

function render(peers = PEERS, extra = {}) {
	const root = fakeRoot();
	renderNetworkCharts(root, peers, { lang: "en", ownNodeId: "NodeID-own", t: fakeT, ...extra });
	return root;
}

test("(B) counts and shares equal network-stats values for the same peers", () => {
	const root = render();
	const total = countTotalValidators(PEERS);
	const { fee, stake } = tallyBuckets(PEERS.validators);
	assert.equal(root.get("totalValidators").textContent, String(total));
	for (const key of FEE_BUCKET_KEYS) {
		const pct = bucketSharePct(fee[key], total).toFixed(1);
		assert.equal(root.get(key).textContent, fakeT("network.bucketCount", "en", { count: fee[key], pct }), key);
	}
	for (const key of STAKE_BUCKET_KEYS) {
		const pct = bucketSharePct(stake[key], total).toFixed(1);
		assert.equal(root.get(key).textContent, fakeT("network.bucketCount", "en", { count: stake[key], pct }), key);
	}
});

test("(B) own row is marked on its own fee and stake buckets only, and its fields are filled", () => {
	const root = render();
	assert.equal(root.get("fee_2_5").attrs.get("data-own"), "true");
	assert.equal(root.get("stake_10_100k").attrs.get("data-own"), "true");
	for (const key of ["fee_2", "fee_5_10", "fee_10p", "stake_2_10k", "stake_100k_1m", "stake_1m_plus"]) {
		assert.equal(root.get(key).attrs.has("data-own"), false, key);
	}
	assert.equal(root.get("self_nodeId").textContent, "NodeID-own");
	assert.equal(root.get("self_fee").textContent, "3%");
	assert.equal(root.get("self_stake").textContent, "50,000 METAL");
	assert.ok(root.get("self_feeBucket").textContent.startsWith("network.feeBucket.fee_2_5|en"));
	assert.ok(root.get("self_stakeBucket").textContent.startsWith("network.stakeBucket.stake_10_100k|en"));
});

test("(B) is_self flag also marks the own row; without any own row nothing is marked and the not-found key shows", () => {
	const flagged = { ...PEERS, own_node_id: undefined, validators: PEERS.validators.map((v, i) => (i === 2 ? { ...v, is_self: true } : v)) };
	const r1 = render(flagged, { ownNodeId: undefined });
	assert.equal(r1.get("fee_5_10").attrs.get("data-own"), "true");
	const none = { ...PEERS, validators: PEERS.validators.filter((v) => v.node_id !== "NodeID-own") };
	const r2 = render(none);
	assert.ok(r2.get("self_nodeId").textContent.startsWith("network.own.notFound|en"));
	for (const key of [...FEE_BUCKET_KEYS, ...STAKE_BUCKET_KEYS]) assert.equal(r2.get(key).attrs.has("data-own"), false, key);
});

test("(B) missing validators array does not throw and shows zero counts", () => {
	const root = render({});
	assert.equal(root.get("totalValidators").textContent, "0");
});
