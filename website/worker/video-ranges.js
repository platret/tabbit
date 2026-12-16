/**
 * The site is static assets, plus this small Worker for /video/* only (wrangler.jsonc `run_worker_first`).
 * Static assets answer a `Range` request with the whole file (200), and Safari will not play a <video> unless the
 * server answers ranges with 206 Partial Content. So for the film this Worker fetches the asset and slices out the
 * bytes asked for. Everything else never reaches this code.
 */

/** Parses a single `bytes=` range against a file of `size` bytes. Returns [start, end] inclusive, or null if unsatisfiable. */
export function parseRange(header, size) {
  const match = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!match || (match[1] === "" && match[2] === "")) return null;
  let start;
  let end;
  if (match[1] === "") {
    // "bytes=-500": the last 500 bytes
    const suffix = Number(match[2]);
    if (suffix === 0) return null;
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number(match[1]);
    end = match[2] === "" ? size - 1 : Math.min(Number(match[2]), size - 1);
  }
  if (start > end || start >= size) return null;
  return [start, end];
}

export default {
  async fetch(request, env) {
    const range = request.headers.get("Range");
    // Ask the asset store for the whole file, keeping conditional headers so ETag revalidation still works.
    const headers = new Headers(request.headers);
    headers.delete("Range");
    const asset = await env.ASSETS.fetch(new Request(request.url, { method: request.method, headers }));

    if (asset.status !== 200) return asset;

    const out = new Headers(asset.headers);
    out.set("Accept-Ranges", "bytes");
    // public/_headers does not reach Worker responses, so the film's cache lifetime is set here (a day).
    out.set("Cache-Control", "public, max-age=86400");
    if (!range) return new Response(asset.body, { status: 200, headers: out });

    const body = await asset.arrayBuffer();
    const size = body.byteLength;
    const bounds = parseRange(range, size);
    if (!bounds) {
      return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}`, "Accept-Ranges": "bytes" } });
    }
    const [start, end] = bounds;
    out.set("Content-Range", `bytes ${start}-${end}/${size}`);
    out.set("Content-Length", String(end - start + 1));
    return new Response(request.method === "HEAD" ? null : body.slice(start, end + 1), { status: 206, headers: out });
  },
};
