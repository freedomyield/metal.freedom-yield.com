// live-status.js の試験。偽の root・偽の時計・偽の fetchFeed・偽の interval だけで動かす。
import { test } from "node:test";
import assert from "node:assert/strict";
import { buildLiveStatusText, mountLiveStatus } from "../../site/assets/js/live-status.js";
import { LIVE_REFRESH_SECONDS, SECONDS_PER_DAY } from "../../site/assets/js/constants.js";

const NOW_UNIX = 1_800_000_000;
const JAPANESE_CHARACTERS = /[　-ヿ㐀-鿿＀-￯]/;
const isoAt = (unix) => new Date(unix * 1000).toISOString();

function makeValidator(overrides = {}) {
  return {
    bootstrap: { pChain: true, xChain: true, cChain: true },
    startTime: NOW_UNIX - 10 * SECONDS_PER_DAY,
    endTime: NOW_UNIX + 20 * SECONDS_PER_DAY,
    observedAt: isoAt(NOW_UNIX - 30),
    ...overrides,
  };
}

const CYCLES = [{ cycle_n: 6, end_unix: NOW_UNIX - 11 * SECONDS_PER_DAY }];

function makeFakeRoot() {
  const fields = {};
  const writeCounts = {};
  for (const name of ["state", "delay", "ago", "cycle", "daysLeft"]) {
    let current = "";
    writeCounts[name] = 0;
    fields[name] = {
      get textContent() {
        return current;
      },
      set textContent(value) {
        current = value;
        writeCounts[name] += 1;
      },
    };
  }
  return {
    fields,
    writeCounts,
    dataset: {},
    querySelector(selector) {
      const match = /^\[data-live-status-field="(\w+)"\]$/.exec(selector);
      return match ? (fields[match[1]] ?? null) : null;
    },
  };
}

function makeFakeTimers() {
  const started = [];
  const cleared = [];
  return {
    started,
    cleared,
    setIntervalImpl(callback, milliseconds) {
      const id = started.length + 1;
      started.push({ id, callback, milliseconds });
      return id;
    },
    clearIntervalImpl(id) {
      cleared.push(id);
    },
  };
}

// feedResults: { validator, uptimeCycles }。値が Error なら取得の失敗。calls に呼ばれた形を残す。
function makeFakeFetchFeed(feedResults, calls = []) {
  return (name, options) => {
    calls.push({ name, options });
    const result = feedResults[name];
    return result instanceof Error ? Promise.reject(result) : Promise.resolve(result);
  };
}

const settle = () => new Promise((resolve) => setImmediate(resolve));

function mountWith({ feedResults, clock, root = makeFakeRoot(), timers = makeFakeTimers(), calls = [], lang = "en", onStateChange }) {
  const handle = mountLiveStatus(root, lang, {
    onStateChange,
    fetchFeedImpl: makeFakeFetchFeed(feedResults, calls),
    nowUnixImpl: () => clock.nowUnix,
    setIntervalImpl: timers.setIntervalImpl,
    clearIntervalImpl: timers.clearIntervalImpl,
  });
  return { handle, root, timers, calls };
}

test("buildLiveStatusText: active の文（en / ja）", () => {
  const input = { observedAgoSeconds: 30, cycleNumber: 7, daysLeft: 20 };
  const en = buildLiveStatusText({ state: "active", reasons: [] }, input, "en");
  assert.deepEqual(en, {
    stateLabel: "Active",
    stateKey: "active",
    delayText: "",
    agoText: "Last observed 30 s ago",
    cycleText: "Cycle 7",
    daysLeftText: "20 days left",
  });
  const ja = buildLiveStatusText({ state: "active", reasons: [] }, input, "ja");
  assert.equal(ja.stateLabel, "稼働中");
  assert.equal(ja.agoText, "最後の観測 30 秒前");
  assert.equal(ja.cycleText, "cycle 7");
  assert.equal(ja.daysLeftText, "残り 20 日");
});

test("buildLiveStatusText: stale の文", () => {
  const text = buildLiveStatusText({ state: "stale", reasons: ["observedAt"] }, { observedAgoSeconds: 1500, cycleNumber: 7, daysLeft: 20 }, "en");
  assert.equal(text.stateKey, "stale");
  assert.equal(text.stateLabel, "Unconfirmed");
  assert.equal(text.delayText, "Observation delayed");
  assert.equal(text.agoText, "Last observed 25 min ago");
  const ja = buildLiveStatusText({ state: "stale", reasons: ["observedAt"] }, { observedAgoSeconds: 1500, cycleNumber: 7, daysLeft: 20 }, "ja");
  assert.equal(ja.stateLabel, "未確認");
  assert.equal(ja.delayText, "観測が遅れています");
});

test("buildLiveStatusText: 遅れの文は stale の時だけ（active・unconfirmed では空）", () => {
  for (const state of ["active", "unconfirmed", "bogus"]) {
    const text = buildLiveStatusText({ state, reasons: [] }, { observedAgoSeconds: 30, cycleNumber: 7, daysLeft: 20 }, "en");
    assert.equal(text.delayText, "", state);
  }
});

test("buildLiveStatusText: unconfirmed の文", () => {
  const text = buildLiveStatusText({ state: "unconfirmed", reasons: ["window"] }, { observedAgoSeconds: 30, cycleNumber: null, daysLeft: null }, "ja");
  assert.equal(text.stateKey, "unconfirmed");
  assert.equal(text.stateLabel, "未確認");
});

test("buildLiveStatusText: 欠け（cycle・daysLeft が null）は空の文字列", () => {
  const text = buildLiveStatusText({ state: "active", reasons: [] }, { observedAgoSeconds: 30, cycleNumber: null, daysLeft: null }, "en");
  assert.equal(text.cycleText, "");
  assert.equal(text.daysLeftText, "");
});

test("buildLiveStatusText: 想定外の state・欠けた入力は unconfirmed に倒れる", () => {
  for (const unexpected of [{ state: "ACTIVE", reasons: [] }, { state: undefined }, {}, null, undefined, { state: 1 }]) {
    const text = buildLiveStatusText(unexpected, { observedAgoSeconds: null, cycleNumber: null, daysLeft: null }, "en");
    assert.equal(text.stateKey, "unconfirmed");
    assert.equal(text.stateLabel, "Unconfirmed");
    assert.equal(text.agoText, "Last observed —");
  }
});

test("buildLiveStatusText: 英語の全ての文に日本語の字が 0", () => {
  const input = { observedAgoSeconds: 30, cycleNumber: 7, daysLeft: 20 };
  for (const state of ["active", "stale", "unconfirmed", "bogus"]) {
    const text = buildLiveStatusText({ state, reasons: [] }, input, "en");
    for (const sentence of Object.values(text)) {
      assert.doesNotMatch(sentence, JAPANESE_CHARACTERS, `${state}: ${sentence}`);
    }
  }
});

test("mountLiveStatus: validator は fresh で取り、active を描く。interval は 2 つ", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root, timers, calls } = mountWith({ feedResults: { validator: makeValidator(), uptimeCycles: CYCLES }, clock });
  await settle();
  assert.equal(root.dataset.liveState, "active");
  assert.equal(root.fields.state.textContent, "Active");
  assert.equal(root.fields.ago.textContent, "Last observed 30 s ago");
  assert.equal(root.fields.cycle.textContent, "Cycle 7");
  assert.equal(root.fields.daysLeft.textContent, "20 days left");
  assert.deepEqual(calls.find((call) => call.name === "validator").options, { fresh: true });
  assert.deepEqual(calls.find((call) => call.name === "uptimeCycles").options, { fresh: true });
  assert.deepEqual(timers.started.map((timer) => timer.milliseconds).sort((a, b) => a - b), [1000, LIVE_REFRESH_SECONDS * 1000]);
});

test("mountLiveStatus: 1 秒ごとに「N 秒前」だけを描き直す", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root, timers } = mountWith({ feedResults: { validator: makeValidator(), uptimeCycles: CYCLES }, clock });
  await settle();
  root.fields.state.textContent = "marker";
  clock.nowUnix += 5;
  timers.started.find((timer) => timer.milliseconds === 1000).callback();
  assert.equal(root.fields.ago.textContent, "Last observed 35 s ago");
  assert.equal(root.fields.state.textContent, "marker");
});

test("mountLiveStatus: 観測が 20 分より古いと stale", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const validator = makeValidator({ observedAt: isoAt(NOW_UNIX - 1500) });
  const { root } = mountWith({ feedResults: { validator, uptimeCycles: CYCLES }, clock });
  await settle();
  assert.equal(root.dataset.liveState, "stale");
  assert.equal(root.fields.state.textContent, "Unconfirmed");
  assert.equal(root.fields.delay.textContent, "Observation delayed");
});

test("mountLiveStatus: 取得の失敗で unconfirmed になり、前の cycle・残りの日の文は残る", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const feedResults = { validator: makeValidator(), uptimeCycles: CYCLES };
  const { root, timers } = mountWith({ feedResults, clock });
  await settle();
  assert.equal(root.dataset.liveState, "active");

  feedResults.validator = new Error("network down");
  clock.nowUnix += 60;
  timers.started.find((timer) => timer.milliseconds === LIVE_REFRESH_SECONDS * 1000).callback();
  await settle();
  assert.equal(root.dataset.liveState, "unconfirmed");
  assert.equal(root.fields.state.textContent, "Unconfirmed");
  assert.equal(root.fields.cycle.textContent, "Cycle 7");
  assert.equal(root.fields.daysLeft.textContent, "20 days left");
  assert.equal(root.fields.ago.textContent, "Last observed 1 min ago");
});

test("mountLiveStatus: uptimeCycles だけの失敗でも unconfirmed（古い値を新しく見せない）", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const feedResults = { validator: makeValidator(), uptimeCycles: new Error("cycles down") };
  const { root } = mountWith({ feedResults, clock });
  await settle();
  assert.equal(root.dataset.liveState, "unconfirmed");
  assert.equal(root.fields.cycle.textContent, "");
});

test("mountLiveStatus: 最初の取得が失敗しても unconfirmed を描き、例外を出さない", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root } = mountWith({ feedResults: { validator: new Error("down"), uptimeCycles: new Error("down") }, clock });
  await settle();
  assert.equal(root.dataset.liveState, "unconfirmed");
  assert.equal(root.fields.ago.textContent, "Last observed —");
});

test("mountLiveStatus: stop() で interval が 2 つとも止まり、止めた後に届いた取得は描かない", async () => {
  const clock = { nowUnix: NOW_UNIX };
  let release;
  const pending = new Promise((resolve) => { release = resolve; });
  const root = makeFakeRoot();
  const timers = makeFakeTimers();
  const handle = mountLiveStatus(root, "en", {
    fetchFeedImpl: (name) => (name === "validator" ? pending : Promise.resolve(CYCLES)),
    nowUnixImpl: () => clock.nowUnix,
    setIntervalImpl: timers.setIntervalImpl,
    clearIntervalImpl: timers.clearIntervalImpl,
  });
  assert.equal(timers.started.length, 2);
  handle.stop();
  assert.deepEqual([...timers.cleared].sort(), timers.started.map((timer) => timer.id).sort());
  release(makeValidator());
  await settle();
  assert.equal(root.dataset.liveState, undefined);
  assert.equal(root.fields.state.textContent, "");
});

test("mountLiveStatus: 日本語でも描く", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root } = mountWith({ feedResults: { validator: makeValidator(), uptimeCycles: CYCLES }, clock, lang: "ja" });
  await settle();
  assert.equal(root.fields.state.textContent, "稼働中");
  assert.equal(root.fields.daysLeft.textContent, "残り 20 日");
});

// ---- onStateChange（W06L）----
function refreshOnce(timers) {
  timers.started.find((timer) => timer.milliseconds === LIVE_REFRESH_SECONDS * 1000).callback();
}

test("mountLiveStatus: onStateChange は状態が変わる時だけ呼ぶ（初回 1 回・active → active は呼ばず・stale で 1 回）", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const feedResults = { validator: makeValidator(), uptimeCycles: CYCLES };
  const received = [];
  const { timers } = mountWith({ feedResults, clock, onStateChange: (liveState) => received.push(liveState.state) });
  await settle();
  assert.deepEqual(received, ["active"]);
  clock.nowUnix += 60;
  feedResults.validator = makeValidator({ observedAt: isoAt(clock.nowUnix - 30) });
  refreshOnce(timers);
  await settle();
  assert.deepEqual(received, ["active"]);
  clock.nowUnix += 2000;
  feedResults.validator = makeValidator({ observedAt: isoAt(NOW_UNIX) });
  refreshOnce(timers);
  await settle();
  assert.deepEqual(received, ["active", "stale"]);
});

test("mountLiveStatus: 取得の失敗で unconfirmed に変わる時も 1 回だけ呼ぶ", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const feedResults = { validator: makeValidator(), uptimeCycles: CYCLES };
  const received = [];
  const { timers } = mountWith({ feedResults, clock, onStateChange: (liveState) => received.push(liveState.state) });
  await settle();
  feedResults.validator = new Error("network down");
  refreshOnce(timers);
  await settle();
  refreshOnce(timers);
  await settle();
  assert.deepEqual(received, ["active", "unconfirmed"]);
});

test("mountLiveStatus: onStateChange が無くても落ちない", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root } = mountWith({ feedResults: { validator: makeValidator(), uptimeCycles: CYCLES }, clock });
  await settle();
  assert.equal(root.dataset.liveState, "active");
});

// ---- W14L: 欠けの表（設計書 6.7）。実物の deriveLiveState を通す。「稼働中」は全てが揃った時だけ ----
async function renderWith(validatorOverrides, { cycles = CYCLES, validator, lang = "en" } = {}) {
  const clock = { nowUnix: NOW_UNIX };
  const feedValidator = validator === undefined ? makeValidator(validatorOverrides) : validator;
  const { root } = mountWith({ feedResults: { validator: feedValidator, uptimeCycles: cycles }, clock, lang });
  await settle();
  return root;
}

test("欠けの表: 全て揃った時だけ「Active」（遅れの文は空）", async () => {
  const root = await renderWith({});
  assert.equal(root.fields.state.textContent, "Active");
  assert.equal(root.fields.delay.textContent, "");
});

const UNCONFIRMED_ROWS = [
  ["bootstrap が無い", { bootstrap: undefined }],
  ["bootstrap が null", { bootstrap: null }],
  ["bootstrap が空", { bootstrap: {} }],
  ["pChain が false", { bootstrap: { pChain: false, xChain: true, cChain: true } }],
  ["xChain が無い", { bootstrap: { pChain: true, cChain: true } }],
  ["cChain が文字列 true", { bootstrap: { pChain: true, xChain: true, cChain: "true" } }],
  ["observedAt が無い", { observedAt: undefined }],
  ["observedAt が読めない", { observedAt: "yesterday" }],
  ["observedAt が数", { observedAt: NOW_UNIX }],
  ["observedAt が未来", { observedAt: isoAt(NOW_UNIX + 600) }],
  ["startTime が無い", { startTime: undefined }],
  ["startTime が読めない", { startTime: "soon" }],
  ["endTime が無い", { endTime: undefined }],
  ["endTime が読めない", { endTime: {} }],
  ["今が startTime より前", { startTime: NOW_UNIX + 1 }],
  ["今が endTime と同じ", { endTime: NOW_UNIX }],
];

for (const [label, overrides] of UNCONFIRMED_ROWS) {
  test(`欠けの表: ${label} → Unconfirmed（遅れの文は出さない）`, async () => {
    const root = await renderWith(overrides);
    assert.equal(root.fields.state.textContent, "Unconfirmed");
    assert.equal(root.fields.delay.textContent, "");
    assert.equal(root.dataset.liveState, "unconfirmed");
  });
}

for (const [label, validator] of [["validator が null", null], ["validator が配列", []], ["validator が文字列", "up"]]) {
  test(`欠けの表: ${label} → Unconfirmed`, async () => {
    const root = await renderWith({}, { validator });
    assert.equal(root.fields.state.textContent, "Unconfirmed");
    assert.equal(root.fields.delay.textContent, "");
  });
}

test("欠けの表: 観測が 20 分ちょうどは Active・1 秒超えると Unconfirmed と「観測が遅れています」", async () => {
  const onTime = await renderWith({ observedAt: isoAt(NOW_UNIX - 1200) });
  assert.equal(onTime.fields.state.textContent, "Active");
  const late = await renderWith({ observedAt: isoAt(NOW_UNIX - 1201) }, { lang: "ja" });
  assert.equal(late.fields.state.textContent, "未確認");
  assert.equal(late.fields.delay.textContent, "観測が遅れています");
});

test("欠けの表: 取得の失敗（validator・uptimeCycles のどちらも）→ Unconfirmed", async () => {
  const validatorDown = await renderWith({}, { validator: new Error("down") });
  assert.equal(validatorDown.fields.state.textContent, "Unconfirmed");
  const cyclesDown = await renderWith({}, { cycles: new Error("down") });
  assert.equal(cyclesDown.fields.state.textContent, "Unconfirmed");
  assert.equal(cyclesDown.fields.delay.textContent, "");
});

test("1 秒の tick: 取り直しが無くても観測が 20 分を過ぎた時に Active をやめる（古い Active を残さない）", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const received = [];
  const { root, timers } = mountWith({
    feedResults: { validator: makeValidator({ observedAt: isoAt(NOW_UNIX - 1190) }), uptimeCycles: CYCLES },
    clock,
    onStateChange: (liveState) => received.push(liveState.state),
  });
  await settle();
  assert.equal(root.fields.state.textContent, "Active");
  clock.nowUnix += 20;
  timers.started.find((timer) => timer.milliseconds === 1000).callback();
  assert.equal(root.fields.state.textContent, "Unconfirmed");
  assert.equal(root.fields.delay.textContent, "Observation delayed");
  assert.equal(root.dataset.liveState, "stale");
  assert.deepEqual(received, ["active", "stale"]);
});

test("1 秒の tick: 取得が失敗した後は、古い validator で Active に戻さない", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const feedResults = { validator: makeValidator(), uptimeCycles: CYCLES };
  const { root, timers } = mountWith({ feedResults, clock });
  await settle();
  feedResults.validator = new Error("down");
  refreshOnce(timers);
  await settle();
  clock.nowUnix += 5;
  timers.started.find((timer) => timer.milliseconds === 1000).callback();
  assert.equal(root.fields.state.textContent, "Unconfirmed");
  assert.equal(root.dataset.liveState, "unconfirmed");
});

// ---- aria-live は状態が変わった時だけ読ませる: 同じ文は書き直さない（状態の欄・遅れの欄）----
test("状態の欄・遅れの欄は、文が変わらない取り直し・tick では書き直さない", async () => {
  const clock = { nowUnix: NOW_UNIX };
  const { root, timers } = mountWith({ feedResults: { validator: makeValidator(), uptimeCycles: CYCLES }, clock });
  await settle();
  const before = { state: root.writeCounts.state, delay: root.writeCounts.delay };
  for (let step = 0; step < 3; step += 1) {
    clock.nowUnix += 60;
    refreshOnce(timers);
    await settle();
    timers.started.find((timer) => timer.milliseconds === 1000).callback();
  }
  assert.equal(root.writeCounts.state, before.state);
  assert.equal(root.writeCounts.delay, before.delay);
  assert.ok(root.writeCounts.ago > 1, "ago は書き直す");
});
