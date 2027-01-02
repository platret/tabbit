import { useEffect, useRef, useState, useSyncExternalStore } from "react";

/** True when the visitor asked for less motion. SSR-safe: false on the server and on the first client render. */
export function useReducedMotion(): boolean {
  const [reduced, setReduced] = useState(false);
  useEffect(() => {
    const mq = window.matchMedia("(prefers-reduced-motion: reduce)");
    const on = () => setReduced(mq.matches);
    on();
    mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, []);
  return reduced;
}

/* The visitor's pause button (components/PauseMotion.tsx) stops everything that plays by itself. React loops read it here;
   CSS loops stop through html.is-paused (styles/base.css). It lasts until the page is left. */
let paused = false;
const listeners = new Set<() => void>();
const listen = (on: () => void) => {
  listeners.add(on);
  return () => void listeners.delete(on);
};

export function setMotionPaused(next: boolean) {
  paused = next;
  document.documentElement.classList.toggle("is-paused", next);
  listeners.forEach((on) => on());
}

/** True while the visitor has paused the page. SSR-safe: false on the server. */
export function useMotionPaused(): boolean {
  return useSyncExternalStore(
    listen,
    () => paused,
    () => false,
  );
}

/**
 * Tracks whether an element is on screen (and the tab is visible), so loops can pause off screen.
 * Usage: const [ref, active] = useInView<HTMLDivElement>();
 */
export function useInView<T extends Element>(rootMargin = "0px", threshold = 0.15) {
  const ref = useRef<T>(null);
  const [active, setActive] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    let onScreen = false;
    const update = () => setActive(onScreen && !document.hidden);
    const io = new IntersectionObserver(
      (list) => {
        // A jump down the page can report "off" and "on" in one call; the last one is how it is now.
        onScreen = list[list.length - 1].isIntersecting;
        update();
      },
      { rootMargin, threshold },
    );
    io.observe(el);
    document.addEventListener("visibilitychange", update);
    return () => {
      io.disconnect();
      document.removeEventListener("visibilitychange", update);
    };
  }, [rootMargin, threshold]);
  return [ref, active] as const;
}

/**
 * Arms the page-wide reveal: every [data-reveal] element fades up once when reached.
 * Elements already on screen are marked seen before arming, so nothing blinks. Called once from App.
 * Content stays visible without JS and under reduced motion (CSS only hides when html.armed is set).
 */
export function useRevealOnScroll() {
  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const els = Array.from(document.querySelectorAll<HTMLElement>("[data-reveal]"));
    const vh = window.innerHeight;
    for (const el of els) {
      const r = el.getBoundingClientRect();
      if (r.top < vh && r.bottom > 0) el.setAttribute("data-seen", "");
    }
    document.documentElement.classList.add("armed");
    const io = new IntersectionObserver(
      (list) => {
        for (const e of list) {
          if (e.isIntersecting) {
            e.target.setAttribute("data-seen", "");
            io.unobserve(e.target);
          }
        }
      },
      { threshold: 0.12, rootMargin: "0px 0px -6% 0px" },
    );
    els.forEach((el) => !el.hasAttribute("data-seen") && io.observe(el));
    return () => io.disconnect();
  }, []);
}
