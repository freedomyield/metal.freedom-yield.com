// Expected values were produced by running the ORIGINAL functions of
// the old network.js (retired 2026-12-07) (feeBucket, stakeBucket extracted by regex and run
// in node:vm; tally loop lines 96-109; share lines 43) on the same inputs.
import test from "node:test";
import assert from "node:assert/strict";
import {
	feeBucket, stakeBucket, tallyBuckets, findOwnValidator,
	countTotalValidators, bucketSharePct,
} from "../../site/assets/js/network-stats.js";

test("feeBucket boundaries match the original", () => {
	const cases = [[2, "fee_2"], [2.005, "fee_2"], [1.99, null], [2.01, "fee_2"], [5, "fee_2_5"],
		[5.01, "fee_5_10"], [10, "fee_5_10"], [10.01, "fee_10p"], [null, null], [NaN, null],
		["3", "fee_2_5"], [0, null], [undefined, null], [Infinity, null]];
	for (const [input, want] of cases) assert.equal(feeBucket(input), want, String(input));
});

test("stakeBucket boundaries match the original", () => {
	const cases = [[0, "stake_2_10k"], [9999, "stake_2_10k"], [10000, "stake_10_100k"], [99999, "stake_10_100k"],
		[100000, "stake_100k_1m"], [999999, "stake_100k_1m"], [1000000, "stake_1m_plus"],
		[null, null], [NaN, null], ["20000", "stake_10_100k"], [-5, "stake_2_10k"]];
	for (const [input, want] of cases) assert.equal(stakeBucket(input), want, String(input));
});

const rows = [
	{ delegation_fee_pct: 2, self_stake_metal: 5000, node_id: "A" },
	{ delegation_fee_pct: 3, self_stake_metal: 50000, node_id: "B", is_self: true },
	{ delegation_fee_pct: 7, self_stake_metal: 500000, node_id: "C" },
	{ delegation_fee_pct: 15, self_stake_metal: 2000000, node_id: "D" },
	{ delegation_fee_pct: null, self_stake_metal: null, node_id: "E" },
	{ delegation_fee_pct: 1, self_stake_metal: 12000, node_id: "F" },
];

test("tallyBuckets counts every row once per axis, unfit rows go to other", () => {
	const t = tallyBuckets(rows);
	assert.deepEqual(t.fee, { fee_2: 1, fee_2_5: 1, fee_5_10: 1, fee_10p: 1, other: 2 });
	assert.deepEqual(t.stake, { stake_2_10k: 1, stake_10_100k: 2, stake_100k_1m: 1, stake_1m_plus: 1, other: 1 });
	assert.deepEqual(tallyBuckets([]).fee, { fee_2: 0, fee_2_5: 0, fee_5_10: 0, fee_10p: 0, other: 0 });
});

test("findOwnValidator: is_self, node id, last match wins, none is null", () => {
	assert.equal(findOwnValidator(rows, undefined).node_id, "B");
	assert.equal(findOwnValidator(rows, "D").node_id, "D");
	assert.equal(findOwnValidator([{ node_id: "X" }], "Y"), null);
	assert.equal(findOwnValidator([], "Y"), null);
	assert.equal(findOwnValidator([{ x: 1 }], undefined), null); // no node_id and no own id must not match
});

test("countTotalValidators and bucketSharePct", () => {
	assert.equal(countTotalValidators({ summary: { active_count: 40 }, validators: rows }), 40);
	assert.equal(countTotalValidators({ summary: { active_count: 0 }, validators: rows }), 6);
	assert.equal(countTotalValidators({ validators: rows }), 6);
	assert.equal(countTotalValidators({}), 0);
	assert.equal(bucketSharePct(1, 6).toFixed(1), "16.7");
	assert.equal(bucketSharePct(3, 0), 0);
	assert.equal(bucketSharePct(0, 6), 0);
});
