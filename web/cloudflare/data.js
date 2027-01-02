// Answers data/* from the bucket, on the same address as the page. Cloudflare serves the page's own files without asking this.
export const NAME = /^data\/v1\/(?:index\.json|events\.json|[a-z-]+\/(?:index\.json|places\.bin|\d{8}_\d{4}\.f16z))$/;

const refuse = (status, words, headers) => new Response(`${words}\n`, { status, headers: { "Cache-Control": "no-store", ...headers } });

export default {
  async fetch(request, { FIELDS, PAGE }) {
    // The page may also be served from one other address, which wrangler.jsonc names. A browser there must be told that it may read these.
    const shared = PAGE ? { "Access-Control-Allow-Origin": PAGE } : {};
    const isHead = request.method === "HEAD";
    if (!isHead && request.method !== "GET") return refuse(405, "Only GET and HEAD", { Allow: "GET, HEAD", ...shared });
    const key = new URL(request.url).pathname.slice(1);
    if (!NAME.test(key)) return refuse(404, "Not found", shared);

    const known = request.headers.get("If-None-Match");
    const object = isHead ? await FIELDS.head(key) : await FIELDS.get(key, known ? { onlyIf: new Headers({ "If-None-Match": known }) } : {});
    if (!object) return refuse(404, "Not found", shared);
    const isField = key.endsWith(".f16z"), headers = {
      "Content-Type": isField || key.endsWith(".bin") ? "application/octet-stream" : "application/json",
      // A field never changes under its name. The others do, every few hours.
      "Cache-Control": isField ? "public, max-age=31536000, immutable" : "public, max-age=300",
      "ETag": object.httpEtag, "X-Content-Type-Options": "nosniff", ...shared,
    };
    if (isHead) return new Response(null, { headers: { ...headers, "Content-Length": String(object.size) } });
    return object.body ? new Response(object.body, { headers }) : new Response(null, { status: 304, headers });
  },
};
