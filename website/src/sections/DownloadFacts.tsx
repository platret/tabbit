/**
 * Under the closing download button: what the click brings with it, before you find out the hard way. Three facts, all
 * said elsewhere on the site: the app's size, the model's size (/models/) and the two permissions (/privacy/).
 */
import type { CSSProperties } from "react";
import { APP_SIZE, MODEL_SIZE, SMALLEST_MODEL } from "../site/facts";
import "./DownloadFacts.css";

export function DownloadFacts() {
  return (
    <dl className="dlfacts" data-reveal style={{ "--d": 5 } as CSSProperties}>
      <div className="dlfacts__item">
        <dt className="label">The app</dt>
        <dd>
          <b>{APP_SIZE}</b>
          <span>Tabbit.dmg, from GitHub.</span>
        </dd>
      </div>
      <div className="dlfacts__item">
        <dt className="label">Then a model</dt>
        <dd>
          <b>{MODEL_SIZE.size}</b>
          <span>
            For the one Tabbit offers on first launch. The smallest in its settings is {SMALLEST_MODEL.size.replace(" ", "\u00a0")}. <a href="/models/">All models</a>
          </span>
        </dd>
      </div>
      <div className="dlfacts__item">
        <dt className="label">Permissions</dt>
        <dd>
          <b>Two</b>
          <span>
            Accessibility and Input Monitoring. Tabbit walks you through them. <a href="/start/">See every step</a>
          </span>
        </dd>
      </div>
    </dl>
  );
}
