// check-incidents-enums.mjs <severity|status> <lang> <feed value>
// 1 つの feed の値を本物の incidents-model に通し、本物の辞書で札の言葉を引く。
// stdout に「画面の鍵<TAB>札の言葉」を 1 行。辞書に鍵が無ければ exit 1。
import { buildIncidentTimeline } from "../../site/assets/js/incidents-model.js";
import { t } from "../../site/assets/js/i18n.js";

const [kind, lang, feedValue] = process.argv.slice(2);
if (kind !== "severity" && kind !== "status") process.exit(2);
const incident = { id: "x", detectionDate: "2026-01-01T00:00:00Z", title: "t", summary: "s", [kind]: feedValue };
const days = buildIncidentTimeline({ incidents: [incident] }, { todayUtc: "2026-01-02" });
const key = days[0].items[0][kind];
console.log(`${key}\t${t(`incidents.${kind}.${key}`, lang)}`);
