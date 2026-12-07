// 今の状態の帯（設計書 6.7）。文を作る部分は純関数、mountLiveStatus だけが root の textContent に触る。
// 取れない時は最後の値を残し、状態だけ unconfirmed にする（古い値を新しく見せない）。

import { fetchFeed } from "./feed-client.js";
import { deriveLiveState, deriveCycleNumber, deriveDaysLeft } from "./derived-values.js";
import { formatAgo } from "./format.js";
import { t } from "./i18n.js";
import { LIVE_REFRESH_SECONDS } from "./constants.js";

// 描く先の属性の名（DOM の作りは型の lane が決める。ここは名だけ）
export const LIVE_STATUS_FIELD_ATTRIBUTE = "data-live-status-field";
export const LIVE_STATUS_FIELD_NAMES = Object.freeze(["state", "ago", "cycle", "daysLeft"]);
const LIVE_STATE_DATASET_KEY = "liveState";

const STATE_KEYS = Object.freeze(["active", "unconfirmed", "stale"]);
const UNCONFIRMED_KEY = "unconfirmed";
const TICK_MILLISECONDS = 1000;
const MILLISECONDS_PER_SECOND = 1000;

// 想定外の state は unconfirmed（安全な側）
function pickStateKey(liveState) {
  const candidate = liveState?.state;
  return STATE_KEYS.includes(candidate) ? candidate : UNCONFIRMED_KEY;
}

export function buildLiveStatusText(liveState, { observedAgoSeconds, cycleNumber, daysLeft }, lang) {
  const stateKey = pickStateKey(liveState);
  return {
    stateLabel: t(`live.${stateKey}`, lang),
    stateKey,
    agoText: t("live.lastObserved", lang, { ago: formatAgo(observedAgoSeconds, lang) }),
    cycleText: cycleNumber === null ? "" : t("live.cycle", lang, { n: cycleNumber }),
    daysLeftText: daysLeft === null ? "" : t("live.daysLeft", lang, { n: daysLeft }),
  };
}

function writeField(rootElement, fieldName, text) {
  const element = rootElement.querySelector(`[${LIVE_STATUS_FIELD_ATTRIBUTE}="${fieldName}"]`);
  if (element) element.textContent = text;
}

function renderLiveStatus(rootElement, text) {
  writeField(rootElement, "state", text.stateLabel);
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
    } catch {
      if (stopped) return;
      liveState = { state: UNCONFIRMED_KEY, reasons: ["fetch"] };
    }
    renderLiveStatus(rootElement, buildCurrentText());
    notifyIfStateChanged();
  }

  const refreshTimer = setIntervalImpl(refresh, LIVE_REFRESH_SECONDS * MILLISECONDS_PER_SECOND);
  const tickTimer = setIntervalImpl(() => {
    if (lastValidator !== null) writeField(rootElement, "ago", buildCurrentText().agoText);
  }, TICK_MILLISECONDS);

  refresh();

  return {
    stop() {
      stopped = true;
      clearIntervalImpl(refreshTimer);
      clearIntervalImpl(tickTimer);
    },
  };
}
