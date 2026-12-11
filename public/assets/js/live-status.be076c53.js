// 今の状態の帯（設計書 6.7）。文を作る部分は純関数、mountLiveStatus だけが root の textContent に触る。
// 取れない時は最後の値を残し、状態だけ unconfirmed にする（古い値を新しく見せない）。

import { fetchFeed } from "./feed-client.1c8d719e.js";
import { deriveLiveState, deriveCycleNumber, deriveDaysLeft } from "./derived-values.b9a20f54.js";
import { formatAgo } from "./format.4485b4bb.js";
import { t } from "./i18n.21de950a.js";
import { LIVE_REFRESH_SECONDS } from "./constants.b5581259.js";

// 描く先の属性の名（DOM の作りは型の lane が決める。ここは名だけ）
export const LIVE_STATUS_FIELD_ATTRIBUTE = "data-live-status-field";
export const LIVE_STATUS_FIELD_NAMES = Object.freeze(["state", "delay", "ago", "cycle", "daysLeft"]);
const LIVE_STATE_DATASET_KEY = "liveState";

const STATE_KEYS = Object.freeze(["active", "unconfirmed", "stale"]);
const UNCONFIRMED_KEY = "unconfirmed";
const STALE_KEY = "stale";
const TICK_MILLISECONDS = 1000;
const MILLISECONDS_PER_SECOND = 1000;

// 想定外の state は unconfirmed（安全な側）。stale は「未確認」の言葉に「観測が遅れています」を添えて見せる（設計書 6.7）
function pickStateKey(liveState) {
  const candidate = liveState?.state;
  return STATE_KEYS.includes(candidate) ? candidate : UNCONFIRMED_KEY;
}

export function buildLiveStatusText(liveState, { observedAgoSeconds, cycleNumber, daysLeft }, lang) {
  const stateKey = pickStateKey(liveState);
  const labelKey = stateKey === STALE_KEY ? UNCONFIRMED_KEY : stateKey;
  return {
    stateLabel: t(`live.${labelKey}`, lang),
    stateKey,
    delayText: stateKey === STALE_KEY ? t("live.stale", lang) : "",
    agoText: t("live.lastObserved", lang, { ago: formatAgo(observedAgoSeconds, lang) }),
    cycleText: cycleNumber === null ? "" : t("live.cycle", lang, { n: cycleNumber }),
    daysLeftText: daysLeft === null ? "" : t("live.daysLeft", lang, { n: daysLeft }),
  };
}

// 同じ文は書き直さない（aria-live の欄を、文が変わらないのに読み上げさせない）
function writeField(rootElement, fieldName, text) {
  const element = rootElement.querySelector(`[${LIVE_STATUS_FIELD_ATTRIBUTE}="${fieldName}"]`);
  if (element && element.textContent !== text) element.textContent = text;
}

function renderLiveStatus(rootElement, text) {
  writeField(rootElement, "state", text.stateLabel);
  writeField(rootElement, "delay", text.delayText);
  writeField(rootElement, "ago", text.agoText);
  writeField(rootElement, "cycle", text.cycleText);
  writeField(rootElement, "daysLeft", text.daysLeftText);
  rootElement.dataset[LIVE_STATE_DATASET_KEY] = text.stateKey;
}

// 読めない observedAt は null（描く側は「—」になる）
function readObservedAtUnix(validator) {
  const epochMs = typeof validator?.observedAt === "string" ? Date.parse(validator.observedAt) : NaN;
  return Number.isNaN(epochMs) ? null : Math.floor(epochMs / MILLISECONDS_PER_SECOND);
}

function readCurrentUnix() {
  return Math.floor(Date.now() / MILLISECONDS_PER_SECOND);
}

export function mountLiveStatus(
  rootElement,
  lang,
  {
    fetchFeedImpl = fetchFeed,
    nowUnixImpl = readCurrentUnix,
    setIntervalImpl = globalThis.setInterval,
    clearIntervalImpl = globalThis.clearInterval,
    onStateChange = null,
  } = {},
) {
  let stopped = false;
  let lastValidator = null;
  let liveState = { state: UNCONFIRMED_KEY, reasons: ["validator"] };
  let cycleNumber = null;
  let daysLeft = null;
  let notifiedStateKey = null;
  let fetchFailed = false;

  // 状態が前と違う時だけ知らせる（初回は notifiedStateKey が null なので 1 回呼ぶ）
  function notifyIfStateChanged() {
    const stateKey = pickStateKey(liveState);
    if (stateKey === notifiedStateKey) return;
    notifiedStateKey = stateKey;
    if (typeof onStateChange === "function") onStateChange(liveState);
  }

  function buildCurrentText() {
    const observedAtUnix = readObservedAtUnix(lastValidator);
    const observedAgoSeconds = observedAtUnix === null ? null : nowUnixImpl() - observedAtUnix;
    return buildLiveStatusText(liveState, { observedAgoSeconds, cycleNumber, daysLeft }, lang);
  }

  async function refresh() {
    try {
      const [validator, cycles] = await Promise.all([
        fetchFeedImpl("validator", { fresh: true }),
        fetchFeedImpl("uptimeCycles", { fresh: true }),
      ]);
      if (stopped) return;
      const nowUnix = nowUnixImpl();
      lastValidator = validator;
      liveState = deriveLiveState(validator, nowUnix);
      cycleNumber = deriveCycleNumber(cycles, validator);
      daysLeft = deriveDaysLeft(validator, nowUnix);
      fetchFailed = false;
    } catch {
      if (stopped) return;
      fetchFailed = true;
      liveState = { state: UNCONFIRMED_KEY, reasons: ["fetch"] };
    }
    renderLiveStatus(rootElement, buildCurrentText());
    notifyIfStateChanged();
  }

  const refreshTimer = setIntervalImpl(refresh, LIVE_REFRESH_SECONDS * MILLISECONDS_PER_SECOND);
  // 取り直しの間にも時は進む。観測が 20 分を過ぎたら、次の取り直しを待たずに「稼働中」をやめる。
  // 取得に失敗した後は、古い validator から状態を作り直さない（「未確認」のまま）
  function tick() {
    if (lastValidator === null) return;
    const nextState = fetchFailed ? liveState : deriveLiveState(lastValidator, nowUnixImpl());
    if (pickStateKey(nextState) !== pickStateKey(liveState)) {
      liveState = nextState;
      renderLiveStatus(rootElement, buildCurrentText());
      notifyIfStateChanged();
      return;
    }
    writeField(rootElement, "ago", buildCurrentText().agoText);
  }

  const tickTimer = setIntervalImpl(tick, TICK_MILLISECONDS);

  refresh();

  return {
    stop() {
      stopped = true;
      clearIntervalImpl(refreshTimer);
      clearIntervalImpl(tickTimer);
    },
  };
}
