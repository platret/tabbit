import { StrictMode } from "react";
import { renderToString } from "react-dom/server";
import App from "./App";

/** Used only at build time by scripts/prerender.mjs: the page as HTML, so it is visible before (and without) JS. */
export function render(): string {
  return renderToString(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
