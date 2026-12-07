// draw-on-view.js・parallax.js の試験が使う偽の DOM・matchMedia・IntersectionObserver・requestAnimationFrame。
export class FakeClassList {
  constructor() { this.names = new Set(); }
  add(name) { this.names.add(name); }
  remove(name) { this.names.delete(name); }
  contains(name) { return this.names.has(name); }
}

export function makeElement({ parentTopPx = 0, parentHeightPx = 400, parallax } = {}) {
  const transforms = [];
  const style = {};
  Object.defineProperty(style, "transform", {
    get() { return transforms.at(-1) ?? ""; },
    set(value) { transforms.push(value); },
  });
  return {
    classList: new FakeClassList(),
    dataset: parallax === undefined ? {} : { parallax },
    style,
    transforms,
    parentElement: { getBoundingClientRect: () => ({ top: parentTopPx, height: parentHeightPx }) },
  };
}

export function makeDoc(elementsBySelector) {
  return { querySelectorAll: (selector) => elementsBySelector[selector] ?? [] };
}

export function makeMedia(initiallyReduced) {
  const listeners = [];
  const query = {
    matches: initiallyReduced,
    addEventListener: (name, listener) => { if (name === "change") listeners.push(listener); },
    flip(reduced) { query.matches = reduced; listeners.forEach((listener) => listener({ matches: reduced })); },
  };
  return { query, matchMedia: () => query };
}

export function makeObserverClass() {
  const instances = [];
  class FakeObserver {
    constructor(callback, options) { this.callback = callback; this.options = options; this.watched = new Set(); instances.push(this); }
    observe(element) { this.watched.add(element); }
    unobserve(element) { this.watched.delete(element); }
    reveal(element) { this.callback([{ target: element, isIntersecting: true }]); }
  }
  return { FakeObserver, instances };
}

export function makeWindow({ reduced = false, innerHeight = 800 } = {}) {
  const media = makeMedia(reduced);
  const listeners = {};
  const frames = [];
  return {
    media,
    frames,
    win: {
      innerHeight,
      matchMedia: media.matchMedia,
      addEventListener: (name, listener) => { (listeners[name] ??= []).push(listener); },
      requestAnimationFrame: (callback) => { frames.push(callback); return frames.length; },
    },
    fire: (name) => (listeners[name] ?? []).forEach((listener) => listener()),
    runFrames: () => { while (frames.length) frames.shift()(); },
  };
}
