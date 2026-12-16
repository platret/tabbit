import { StrictMode } from "react";
import { createRoot, hydrateRoot } from "react-dom/client";
import "@fontsource-variable/figtree";
import "@fontsource/jetbrains-mono/latin-400.css";
import "@fontsource/jetbrains-mono/latin-500.css";
import "./styles/tokens.css";
import "./styles/base.css";
import App from "./App";

const root = document.getElementById("root")!;
const app = (
  <StrictMode>
    <App path={window.location.pathname} />
  </StrictMode>
);
// The build prerenders every page into #root (scripts/prerender.mjs), so the first paint is the finished page.
if (root.firstElementChild) hydrateRoot(root, app);
else createRoot(root).render(app);
