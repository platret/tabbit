/** dist/404.html: Cloudflare serves it with status 404 for any unknown URL (wrangler.jsonc "404-page"). noindex. */
import { GetButton } from "../components/GetTabbit";
import { DocPage } from "./DocPage";

export function NotFoundPage() {
  return (
    <DocPage
      label="404"
      title="This page doesn't exist."
      lead="The link may be old, or the address may have a typo. Tabbit, the free AI autocomplete for Mac, is one click away."
    >
      <div className="doc__actions">
        <a className="btn btn--secondary" href="/">
          Go to the home page
        </a>
        <GetButton />
      </div>
    </DocPage>
  );
}
