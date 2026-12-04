// takomic.shibehasu.com is retired: Takomic now lives on GitHub.
// Every old URL is sent to its new home with a permanent redirect.
const PAGES = "https://sosakubito-cyber.github.io/takomic";
const RELEASES = "https://github.com/sosakubito-cyber/takomic/releases/latest/download";

export default {
  async fetch(request) {
    const { pathname } = new URL(request.url);
    let target;
    if (pathname === "/download/Takomic.exe" || pathname === "/download/Takomic.exe.sha256") {
      target = RELEASES + pathname.slice("/download".length);
    } else if (pathname.startsWith("/support") || pathname.startsWith("/privacy")) {
      target = PAGES + pathname.replace(/^\/(support|privacy)\/?.*$/, "/$1/");
    } else {
      target = PAGES + "/";
    }
    return Response.redirect(target, 301);
  },
};
