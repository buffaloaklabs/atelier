// Drawing Room's reader of a loaded product page (decision 433). It runs in its own content world after the page's
// scripts, reads what the page says about its product, and returns it as one object; it changes nothing on the page.
// The same file is the Safari extension's reader (decision 500): one expression whose value is the page's JSON, run
// by the hidden view's `evaluateJavaScript` and injected by the extension's `scripting.executeScript`.
(() => {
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
  // The dimensions and specifications sections, read from the DOM even while collapsed, since innerText leaves hidden
  // text out (decision 450): each heading, tab or toggle named for them, and the panel it opens.
  const blockTags = new Set(["P", "DIV", "LI", "TR", "DT", "DD", "H1", "H2", "H3", "H4", "H5", "H6", "SECTION", "UL", "OL",
    "TABLE", "TBODY", "BR", "DETAILS", "SUMMARY"]);
  const linesOf = (root) => {
    const parts = [];
    const walk = (node) => {
      if (node.nodeType === Node.TEXT_NODE) { parts.push(node.textContent); return; }
      if (node.nodeType !== Node.ELEMENT_NODE || ["SCRIPT", "STYLE", "NOSCRIPT", "SVG"].includes(node.tagName)) { return; }
      const block = blockTags.has(node.tagName);
      if (block) { parts.push("\n"); }
      node.childNodes.forEach(walk);
      if (block) { parts.push("\n"); } else if (node.tagName === "TD" || node.tagName === "TH") { parts.push(" "); }
    };
    walk(root);
    return parts.join("").split("\n").map((line) => line.replace(/\s+/g, " ").trim()).filter((line) => line).join("\n");
  };
  const sectionName = /^(product |item |overall |size (and|&) )?(dimensions|measurements|specifications|specs)( (and|&) (specifications|care|materials|details))?$/i;
  const panels = [];
  document.querySelectorAll("button, summary, h2, h3, h4, h5, [role=tab], [aria-controls], [aria-expanded]").forEach((toggle) => {
    if (panels.length >= 6 || !sectionName.test((toggle.textContent || "").replace(/\s+/g, " ").trim())) { return; }
    let panel = null;
    const controls = toggle.getAttribute("aria-controls");
    if (controls) { panel = document.getElementById(controls); }
    if (!panel && toggle.tagName === "SUMMARY") { panel = toggle.parentElement; }
    if (!panel) { panel = toggle.nextElementSibling; }
    if (panel && !panels.includes(panel)) { panels.push(panel); }
  });
  const detailsText = panels.map(linesOf).join("\n").slice(0, 100000);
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
    detailsText: detailsText,
  };
  if (canonical && canonical.getAttribute("href")) { result.canonicalURL = absolute(canonical.getAttribute("href")); }
  return JSON.stringify(result);
})();
