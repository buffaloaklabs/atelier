// Drawing Room's reader of a loaded product page (decision 433). It runs in its own content world after the page's
// scripts, reads what the page says about its product, and returns it as one object; it changes nothing on the page.
const absolute = (value) => {
  try { return new URL(value, document.baseURI).href; } catch (error) { return null; }
};
const text = (element) => (element ? (element.getAttribute("content") || element.textContent || "").trim() : "");
const canonical = document.querySelector('link[rel="canonical"]');
const jsonLD = Array.from(document.querySelectorAll('script[type="application/ld+json"]'))
  .map((script) => script.textContent || "")
  .slice(0, 50);
const microdata = Array.from(document.querySelectorAll("[itemscope][itemtype]"))
  .filter((item) => !item.parentElement || !item.parentElement.closest("[itemscope]"))
  .slice(0, 20)
  .map((item) => {
    const properties = {};
    item.querySelectorAll("[itemprop]").forEach((element) => {
      const owner = element.parentElement ? element.parentElement.closest("[itemscope]") : null;
      if (owner !== item) { return; }
      let value;
      if (element.hasAttribute("itemscope")) {
        const name = element.querySelector('[itemprop="name"]');
        value = name ? text(name) : text(element);
        if (element.getAttribute("itemprop") === "offers") {
          element.querySelectorAll("[itemprop]").forEach((inner) => {
            const key = inner.getAttribute("itemprop");
            (properties[key] = properties[key] || []).push(text(inner));
          });
        }
      } else if (element.tagName === "IMG") {
        value = absolute(element.getAttribute("src") || "");
      } else if (element.tagName === "A" || element.tagName === "LINK") {
        value = element.getAttribute("href") ? absolute(element.getAttribute("href")) : text(element);
      } else {
        value = text(element);
      }
      element.getAttribute("itemprop").split(/\s+/).forEach((key) => {
        if (key && value) { (properties[key] = properties[key] || []).push(value); }
      });
    });
    return { type: item.getAttribute("itemtype") || "", properties: properties };
  });
const arLinks = Array.from(document.querySelectorAll('a[rel~="ar"]'))
  .map((link) => absolute(link.getAttribute("href") || ""))
  .filter((value) => value);
const modelViewers = Array.from(document.querySelectorAll("model-viewer")).map((viewer) => ({
  src: viewer.getAttribute("src") ? absolute(viewer.getAttribute("src")) : null,
  iosSrc: viewer.getAttribute("ios-src") ? absolute(viewer.getAttribute("ios-src")) : null,
}));
const images = Array.from(document.images)
  .slice(0, 400)
  .map((image) => {
    let url = image.currentSrc || image.src || "";
    const candidates = (image.getAttribute("srcset") || "")
      .split(",")
      .map((part) => part.trim().split(/\s+/))
      .filter((part) => part[0]);
    // The largest candidate, whatever the screen's scale chose: the photo a generation is made from.
    if (candidates.length > 0) {
      const size = (part) => parseFloat((part[1] || "1x").replace(/[wx]$/, "")) || 0;
      url = candidates.reduce((best, part) => (size(part) > size(best) ? part : best))[0];
    }
    const width = image.naturalWidth || parseInt(image.getAttribute("width") || "0", 10) || 0;
    const height = image.naturalHeight || parseInt(image.getAttribute("height") || "0", 10) || 0;
    return { url: absolute(url), width: width, height: height, alt: image.getAttribute("alt") || "" };
  })
  .filter((image) => image.url);
const openGraphImages = Array.from(document.querySelectorAll('meta[property="og:image"]'))
  .map((meta) => absolute(meta.getAttribute("content") || ""))
  .filter((value) => value);
const visibleText = (document.body ? document.body.innerText : "").slice(0, 100000);
const result = {
  finalURL: document.location.href,
  title: document.title || "",
  jsonLD: jsonLD,
  microdata: microdata,
  arLinks: arLinks,
  modelViewers: modelViewers,
  images: images,
  openGraphImages: openGraphImages,
  visibleText: visibleText,
};
if (canonical && canonical.getAttribute("href")) { result.canonicalURL = absolute(canonical.getAttribute("href")); }
return JSON.stringify(result);
