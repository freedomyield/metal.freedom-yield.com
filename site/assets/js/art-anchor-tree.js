// 記録の根の木（ホームの絵 6）。8 粒 → 4 → 2 → 1 の線を引き、根の箱に根のハッシュの先頭 8 字を置く。
// model だけを読んで描く（取得しない・JSON を読まない・色の値を書かない。色は home-art-anchor.css の変数）。
// 下の 3 つの共通の道具（createSvgNode・clearSvg・paintImage）は art-anchor-chain.js・art-stake-layers.js も使う。

export const SVG_NS = "http://www.w3.org/2000/svg";
export const MISSING_TEXT = "—";

const PART_NAME = "art-anchor-tree";
const VIEWBOX = "0 0 760 360";
const LEAF_COUNT = 8;
const LEAF_FIRST_X = 70;
const LEAF_PITCH_X = 88;
const LEVEL_Y = [330, 250, 170, 96]; // 葉 → 4 → 2 → 根
const NODE_RADIUS = { leaf: 7, inner: 5 };
const BLOCK = { y: 8, width: 160, height: 60, radius: 14, hashBaselineY: 46 };
const HASH_HEAD_PATTERN = /^[0-9a-f]{8}$/i;
const HASH_ELLIPSIS = "…";

export function createSvgNode(svg, tagName, attributes = {}, text) {
  const node = svg.ownerDocument.createElementNS(SVG_NS, tagName);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, String(value));
  if (text !== undefined) node.textContent = text;
  return node;
}

const DRAWN_ATTRIBUTES = ["viewBox", "role", "aria-labelledby", "aria-describedby"];

// 子を全て消し、描かなかった時に読み上げに出ない形にする（何も描かない時の安全な側）。
export function clearSvg(svg) {
  svg.replaceChildren();
  for (const name of DRAWN_ATTRIBUTES) svg.removeAttribute(name);
  svg.setAttribute("aria-hidden", "true");
}

// 図の役（role="img"・title・desc）と viewBox をつけ、子を root だけに入れ替える。
export function paintImage(svg, { partName, viewBox, label, description, root }) {
  const idBase = svg.getAttribute("id") || partName;
  const title = createSvgNode(svg, "title", { id: `${idBase}-title` }, String(label ?? ""));
  const desc = createSvgNode(svg, "desc", { id: `${idBase}-desc` }, String(description ?? ""));
  svg.removeAttribute("aria-hidden");
  svg.setAttribute("viewBox", viewBox);
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-labelledby", `${idBase}-title`);
  svg.setAttribute("aria-describedby", `${idBase}-desc`);
  svg.replaceChildren(title, desc, root);
}

const formatCoordinate = (value) => Number(value.toFixed(1));

function buildTreeLevels() {
  const leaves = Array.from({ length: LEAF_COUNT }, (_, index) => ({ x: LEAF_FIRST_X + index * LEAF_PITCH_X, y: LEVEL_Y[0] }));
  const levels = [leaves];
  for (let depth = 1; depth < LEVEL_Y.length; depth += 1) {
    const lower = levels[depth - 1];
    levels.push(Array.from({ length: lower.length / 2 }, (_, index) => ({
      x: (lower[2 * index].x + lower[2 * index + 1].x) / 2,
      y: LEVEL_Y[depth],
    })));
  }
  return levels;
}

function edgePath(lower, upper) {
  const midY = (lower.y + upper.y) / 2;
  return `M${formatCoordinate(lower.x)} ${lower.y} C${formatCoordinate(lower.x)} ${midY} ${formatCoordinate(upper.x)} ${midY} ${formatCoordinate(upper.x)} ${upper.y}`;
}

function buildEdges(svg, levels) {
  const group = createSvgNode(svg, "g", { class: `${PART_NAME}__edges` });
  for (let depth = 0; depth < levels.length - 1; depth += 1) {
    levels[depth].forEach((point, index) => {
      const parent = levels[depth + 1][Math.floor(index / 2)];
      group.append(createSvgNode(svg, "path", { class: `art-line ${PART_NAME}__edge`, d: edgePath(point, parent), pathLength: 1 }));
    });
  }
  return group;
}

function buildNodes(svg, levels) {
  const group = createSvgNode(svg, "g", { class: `${PART_NAME}__nodes` });
  levels.slice(0, -1).forEach((points, depth) => {
    const isLeaf = depth === 0;
    for (const point of points) {
      group.append(createSvgNode(svg, "circle", {
        class: isLeaf ? `${PART_NAME}__leaf` : `${PART_NAME}__node`,
        cx: formatCoordinate(point.x), cy: point.y, r: isLeaf ? NODE_RADIUS.leaf : NODE_RADIUS.inner,
      }));
    }
  });
  return group;
}

function hashBoxText(rootHashHead) {
  return typeof rootHashHead === "string" && HASH_HEAD_PATTERN.test(rootHashHead) ? rootHashHead + HASH_ELLIPSIS : MISSING_TEXT;
}

function buildRootBlock(svg, rootPoint, rootHashHead) {
  const group = createSvgNode(svg, "g", { class: `${PART_NAME}__root` });
  const blockX = rootPoint.x - BLOCK.width / 2;
  group.append(
    createSvgNode(svg, "path", { class: `art-line ${PART_NAME}__stem`, d: `M${formatCoordinate(rootPoint.x)} ${rootPoint.y} L${formatCoordinate(rootPoint.x)} ${BLOCK.y + BLOCK.height}`, pathLength: 1 }),
    createSvgNode(svg, "rect", { class: `${PART_NAME}__block`, x: formatCoordinate(blockX), y: BLOCK.y, width: BLOCK.width, height: BLOCK.height, rx: BLOCK.radius }),
    createSvgNode(svg, "text", { class: `${PART_NAME}__hash`, x: formatCoordinate(rootPoint.x), y: BLOCK.y + BLOCK.hashBaselineY, "text-anchor": "middle" }, hashBoxText(rootHashHead)),
  );
  return group;
}

export function renderAnchorTree(svg, model) {
  const { rootHashHead, label, description } = model ?? {};
  const levels = buildTreeLevels();
  const root = createSvgNode(svg, "g", { class: PART_NAME });
  root.append(buildEdges(svg, levels), buildNodes(svg, levels), buildRootBlock(svg, levels[levels.length - 1][0], rootHashHead));
  paintImage(svg, { partName: PART_NAME, viewBox: VIEWBOX, label, description, root });
}
