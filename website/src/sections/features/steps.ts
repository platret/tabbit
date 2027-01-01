/**
 * Tiny frame scripts for the feature cards (the same idea as GhostDemo's compiler, shared by the five
 * bespoke card demos). A script is a flat list of whole-state frames, each with how long it stays.
 * One setTimeout walks the list; the loop pauses off screen and in a hidden tab; reduced motion and the
 * server render show the `rest` frame (the most telling finished still of each demo).
 */
import { useEffect, useState } from "react";
import { useInView, useMotionPaused, useReducedMotion } from "../../lib/motion";

export type Frame<S> = S & { ms: number };
export type Script<S> = { frames: Frame<S>[]; rest: number };
type StrKeys<S> = { [K in keyof S]: S[K] extends string ? K : never }[keyof S];

export function script<S extends object>(init: S) {
  let s: S = init;
  const list: Frame<S>[] = [];
  let rest = -1;
  const api = {
    /** set part of the state, stay `ms` */
    to(patch: Partial<S>, ms: number) {
      s = { ...s, ...patch };
      list.push({ ...s, ms });
      return api;
    },
    /** type `text` onto a string field, one frame per character with a little human jitter */
    type(key: StrKeys<S>, text: string, ms = 46) {
      for (let c = 0; c < text.length; c++) {
        const next = String(s[key]) + text[c];
        api.to({ [key]: next } as unknown as Partial<S>, ms + ((c * 7) % 5) * 9);
      }
      return api;
    },
    /** stay longer on the last frame */
    hold(ms: number) {
      if (list.length) list[list.length - 1].ms += ms;
      return api;
    },
    /** the last frame is the still shown before the loop starts and under reduced motion */
    rest() {
      rest = list.length - 1;
      return api;
    },
    end(): Script<S> {
      return { frames: list, rest: rest < 0 ? list.length - 1 : rest };
    },
  };
  return api;
}

export function useSteps<S>({ frames, rest }: Script<S>) {
  const [i, setI] = useState(rest);
  const [ref, active] = useInView<HTMLDivElement>("0px", 0.3);
  const reduced = useReducedMotion();
  const paused = useMotionPaused();
  useEffect(() => {
    if (reduced) {
      setI(rest);
      return;
    }
    if (!active || paused) return;
    const id = window.setTimeout(() => setI((n) => (n + 1) % frames.length), frames[i]?.ms ?? 400);
    return () => window.clearTimeout(id);
  }, [i, active, reduced, paused, frames, rest]);
  return [ref, frames[i] ?? frames[rest]] as const;
}
