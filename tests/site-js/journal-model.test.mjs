import { test } from "node:test";
import assert from "node:assert/strict";
import {
	formatDateRange, formatDuration, formatUptime, computeMedian,
	sortCyclesNewestFirst, summarizeCycles, describeNotes,
} from "../../site/assets/js/journal-model.js";

// 期待の値は 移した元の旧の journal.js（2026-12-07 に消した）の式で先に出した値。
test("formatDateRange: 日付の頭 10 字を矢印で結ぶ・欠けは —", () => {
	assert.equal(formatDateRange("2026-05-19T04:00:00Z", "2026-06-19T04:00:00Z"), "2026-05-19 → 2026-06-19");
	assert.equal(formatDateRange("", "2026-06-19T04:00:00Z"), "—");
	assert.equal(formatDateRange(undefined, undefined), "—");
	assert.equal(formatDateRange(null, "x"), "—");
});

test("formatDuration: 英語は単複・日本語は「N 日」・数でなければ —", () => {
	assert.equal(formatDuration(1, "en"), "1 day");
	assert.equal(formatDuration(30, "en"), "30 days");
	assert.equal(formatDuration(0, "en"), "0 days");
	assert.equal(formatDuration(30, "ja"), "30 日");
	assert.equal(formatDuration("30", "en"), "—");
	assert.equal(formatDuration(undefined, "ja"), "—");
});

test("formatUptime: 小数 2 桁の % ・数でなければ —", () => {
	assert.equal(formatUptime(99.5), "99.50%");
	assert.equal(formatUptime(100), "100.00%");
	assert.equal(formatUptime(99.999), "100.00%");
	assert.equal(formatUptime(null), "—");
	assert.equal(formatUptime("99"), "—");
});

test("computeMedian: 奇数・偶数・空・並べ替えの元を変えない", () => {
	assert.equal(computeMedian([3, 1, 2]), 2);
	assert.equal(computeMedian([4, 1, 3, 2]), 2.5);
	assert.equal(computeMedian([]), null);
	const src = [3, 1, 2];
	computeMedian(src);
	assert.deepEqual(src, [3, 1, 2]);
});

test("sortCyclesNewestFirst: cycle_n の降順・元を変えない", () => {
	const src = [{ cycle_n: 1 }, { cycle_n: 3 }, { cycle_n: 2 }];
	assert.deepEqual(sortCyclesNewestFirst(src).map(c => c.cycle_n), [3, 2, 1]);
	assert.deepEqual(src.map(c => c.cycle_n), [1, 3, 2]);
});

test("summarizeCycles: 件数と、数の稼働率だけの中央値", () => {
	assert.deepEqual(summarizeCycles([]), { count: 0, medianUptimeText: "—" });
	assert.deepEqual(
		summarizeCycles([{ final_uptime_pct: 99 }, { final_uptime_pct: 100 }, { final_uptime_pct: "x" }, {}]),
		{ count: 4, medianUptimeText: "99.50%" },
	);
	assert.deepEqual(summarizeCycles([{ final_uptime_pct: 98.123 }]), { count: 1, medianUptimeText: "98.12%" });
});

test("describeNotes: 空白だけ・非文字列は未記入の文言", () => {
	assert.deepEqual(describeNotes("  ok  ", "en"), { text: "ok", empty: false });
	assert.deepEqual(describeNotes("   ", "en"), { text: "(No notes recorded)", empty: true });
	assert.deepEqual(describeNotes(undefined, "ja"), { text: "(ノート未記入)", empty: true });
	assert.deepEqual(describeNotes(5, "en"), { text: "(No notes recorded)", empty: true });
});
