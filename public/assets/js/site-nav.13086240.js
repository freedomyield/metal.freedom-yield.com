// グローバルナビの開閉（1024px（64rem）より狭い時だけ効く）。開閉の動きと閉じる条件だけを持つ。
// head で同期に読む普通の script（module にしない）: 本文を描く前に html へ data-nav-js を付け、畳んだ形で最初から描く。
// この JS が動かない時は html に data-nav-js が付かず、CSS は全ての項目を帯の下に見せる（安全な側）。
// 型は「開閉する案内」: 焦点を閉じ込めない。Esc・外を押す・焦点が帯の外へ出る・広い画面に戻る で閉じ、
// Esc の時だけ焦点を「メニュー」のボタンへ戻す。
(() => {
  const NAV_SELECTOR = "[data-site-nav]";
  const NAV_TOGGLE_SELECTOR = ".site-nav__toggle";
  const NAV_JS_ATTRIBUTE = "data-nav-js";
  const NAV_OPEN_ATTRIBUTE = "data-open";
  const NAV_WIDE_QUERY = "(min-width: 64rem)"; // site-nav.css の @media と同じ値

  function setNavOpen(nav, toggle, isOpen) {
    toggle.setAttribute("aria-expanded", String(isOpen));
    nav.toggleAttribute(NAV_OPEN_ATTRIBUTE, isOpen);
  }

  function bindSiteNav(nav) {
    const toggle = nav.querySelector(NAV_TOGGLE_SELECTOR);
    if (!toggle) return;
    const close = () => setNavOpen(nav, toggle, false);

    toggle.addEventListener("click", () => {
      setNavOpen(nav, toggle, toggle.getAttribute("aria-expanded") !== "true");
    });
    document.addEventListener("keydown", (event) => {
      if (event.key !== "Escape" || !nav.hasAttribute(NAV_OPEN_ATTRIBUTE)) return;
      close();
      toggle.focus();
    });
    document.addEventListener("click", (event) => {
      if (nav.hasAttribute(NAV_OPEN_ATTRIBUTE) && !nav.contains(event.target)) close();
    });
    nav.addEventListener("focusout", (event) => {
      if (event.relatedTarget && !nav.contains(event.relatedTarget)) close();
    });
    window.matchMedia(NAV_WIDE_QUERY).addEventListener("change", (query) => {
      if (query.matches) close();
    });
  }

  function bindAll() {
    document.querySelectorAll(NAV_SELECTOR).forEach(bindSiteNav);
  }

  document.documentElement.setAttribute(NAV_JS_ATTRIBUTE, "");
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", bindAll);
  else bindAll();
})();
