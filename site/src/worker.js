// Static pages come from ./public (Workers static assets). Only /download/* reaches this code
// path with a body from R2, because the Windows build (~61 MB) is larger than an asset may be.
const FILES = {
  "/download/Takomic.exe": { key: "Takomic.exe", type: "application/vnd.microsoft.portable-executable" },
  "/download/Takomic.exe.sha256": { key: "Takomic.exe.sha256", type: "text/plain; charset=utf-8" },
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol === "http:") {
      url.protocol = "https:";
      return Response.redirect(url.toString(), 301);
    }
    const file = FILES[url.pathname];
    if (!file) return env.ASSETS.fetch(request);
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405 });
    }
    const obj = request.method === "HEAD" ? await env.DOWNLOADS.head(file.key) : await env.DOWNLOADS.get(file.key);
    if (!obj) return new Response("Not found", { status: 404 });
    const headers = new Headers({
      "content-type": file.type,
      "content-length": String(obj.size),
      "etag": obj.httpEtag,
      "cache-control": "public, max-age=300",
      "x-content-type-options": "nosniff",
      "strict-transport-security": "max-age=31536000; includeSubDomains",
      "content-security-policy": "default-src 'none'; frame-ancestors 'none'",
      "referrer-policy": "no-referrer",
    });
    if (file.key.endsWith(".exe")) headers.set("content-disposition", 'attachment; filename="Takomic.exe"');
    return new Response(request.method === "HEAD" ? null : obj.body, { headers });
  },
};
