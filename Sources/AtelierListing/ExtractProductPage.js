// Drawing Room's reader of a loaded product page (decision 433). It runs in its own content world after the page's
// scripts, reads what the page says about its product, and returns it as one object; it changes nothing on the page.
// The same file is the Safari extension's reader (decision 500): one expression whose value is the page's JSON, run
// by the hidden view's `evaluateJavaScript` and injected by the extension's `scripting.executeScript`.
(() => {
  // A string cut to `limit` UTF-16 units without splitting a surrogate pair, and every string made well formed before
  // it is written, since a lone surrogate is JSON Foundation refuses (decision 803).
  const cut = (value, limit) => {
    if (value.length <= limit) { return value; }
    const last = value.charCodeAt(limit - 1);
    return value.slice(0, last >= 0xD800 && last <= 0xDBFF ? limit - 1 : limit);
  };
  const wellFormed = (value) => (typeof value.toWellFormed === "function"
    ? value.toWellFormed()
    : value.replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g, "\uFFFD"));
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
  // A Cylindo viewer's product, which names no model file on the page: its AR model is asked of Cylindo's content
  // service by the customer, the product's code and the features the viewer shows (decision 857). The features are the
  // viewer's live `features` property when it is a plain object of strings, since the site's script applies the
  // shopper's selection there and leaves the `configuration` attribute at the page's default; else the attribute. Each
  // name and value is percent-encoded, so a comma or colon inside one cannot break the list. The property belongs to
  // the page's own script world, so this script, read in its own world, sees it only when run in the page's; the
  // hidden view and the extension read the page there too and take only these viewers from that read. A viewer laid
  // out on the page comes first, before the hidden thumbnails (decision 858).
  const liveConfiguration = (viewer) => {
    try {
      const features = viewer.features;
      if (!features || typeof features !== "object" || Array.isArray(features)) { return null; }
      const entries = Object.entries(features);
      if (entries.length === 0 || entries.length > 40) { return null; }
      const plain = entries.every(([name, value]) => typeof value === "string" && name.length > 0
        && name.length <= 200 && value.length > 0 && value.length <= 200);
      if (!plain) { return null; }
      return entries.map(([name, value]) => encodeURIComponent(name) + ":" + encodeURIComponent(value)).join(",");
    } catch (error) {
      return null;
    }
  };
  const isRendered = (element) => {
    try {
      if (element.getClientRects().length === 0) { return false; }
      const style = window.getComputedStyle(element);
      return style.display !== "none" && style.visibility !== "hidden";
    } catch (error) {
      return false;
    }
  };
  const cylindoViewers = Array.from(document.querySelectorAll("cylindo-viewer"))
    .slice(0, 100)
    .map((viewer, index) => ({
      viewer: {
        customerID: cut(viewer.getAttribute("customer-id") || "", 40),
        code: cut(viewer.getAttribute("code") || "", 200),
        configuration: cut(liveConfiguration(viewer) || viewer.getAttribute("configuration") || "", 2000),
      },
      rendered: isRendered(viewer),
      index: index,
    }))
    .sort((a, b) => (a.rendered === b.rendered ? a.index - b.index : (a.rendered ? -1 : 1)))
    .map((entry) => entry.viewer)
    .filter((viewer) => viewer.customerID && viewer.code)
    .filter((viewer, index, all) => all.findIndex((other) => other.customerID === viewer.customerID
      && other.code === viewer.code && other.configuration === viewer.configuration) === index)
    .slice(0, 4);
  // Model files the page downloaded itself, from its network log, the query kept for the download: a viewer that
  // fetches its model only when opened and hands it to `<model-viewer>` as a `blob:` address leaves it nowhere else
  // (decision 800).
  const modelFile = /\.(glb|gltf|usdz|reality)$/i;
  const resources = typeof performance !== "undefined" && performance.getEntriesByType
    ? performance.getEntriesByType("resource") : [];
  const loadedModels = resources
    .map((entry) => entry.name)
    .filter((name) => { try { return modelFile.test(new URL(name).pathname); } catch (error) { return false; } })
    .filter((name, index, all) => all.indexOf(name) === index)
    .slice(0, 20);
  // The page's data, the JSON some storefronts build the page from: every string in it, and every small object, for
  // what the page shows only once a tab or a viewer is opened (decisions 1858 and 1859).
  const dataStrings = [];
  const dataObjects = [];
  Array.from(document.querySelectorAll('script[type="application/json"]')).slice(0, 20).forEach((script) => {
    const source = script.textContent || "";
    if (source.length > 8000000) { return; }
    let root = null;
    try { root = JSON.parse(source); } catch (error) { return; }
    const waiting = [root];
    for (let count = 0; waiting.length > 0 && count < 400000; count += 1) {
      const value = waiting.pop();
      if (typeof value === "string") {
        if (value.length < 2000) { dataStrings.push(value); }
      } else if (value && typeof value === "object") {
        const inner = Object.values(value);
        if (!Array.isArray(value) && inner.length <= 8) { dataObjects.push(inner); }
        for (let index = inner.length - 1; index >= 0; index -= 1) { waiting.push(inner[index]); }
      }
    }
  });
  // The page of the product's own 3D viewer, when the site keeps it on a page of its own: an address on this site,
  // framed here or named in the page's data, with "3d" or a viewer's name as a part of its path. A page may name one
  // for each size it sells, so among several only the one that carries the product's code from this page's address is
  // taken, and none when that does not settle it (decision 1858).
  const viewerPath = /(^|[\/_.-])(3d|(3d|ar|model)-?viewer)([\/_.-]|$)/i;
  const viewerPages = Array.from(document.querySelectorAll("iframe[src]"))
    .map((frame) => frame.getAttribute("src") || "")
    .concat(dataStrings.filter((value) => /^(https?|file):\/\/\S+$/i.test(value)))
    .map(absolute)
    .filter((value) => {
      try {
        const address = new URL(value);
        const last = address.pathname.split("/").pop();
        return address.protocol === location.protocol && address.host === location.host
          && address.pathname !== location.pathname && viewerPath.test(address.pathname)
          && (/\.html?$/i.test(last) || !last.includes("."));
      } catch (error) { return false; }
    })
    .filter((value, index, all) => all.indexOf(value) === index);
  const productCodes = (location.pathname.split("/").filter((part) => part).pop() || "").toLowerCase()
    .replace(/\.html?$/, "").split(/[-_.]/)
    .filter((part) => part.length >= 5 && /\d/.test(part) && /[a-z]/.test(part));
  const ownViewerPages = viewerPages.filter((value) => {
    const path = new URL(value).pathname.toLowerCase();
    return productCodes.some((code) => path.includes(code));
  });
  const viewerPage = ownViewerPages.length === 1 ? ownViewerPages[0]
    : (viewerPages.length === 1 && ownViewerPages.length === 0 ? viewerPages[0] : null);
  // A size the page's data names with its axes, "Dimensions (WxHxD)" beside "56.7 x 32.5 x 1.0 in", one line each; a
  // label given two values is some other product's as well, and is left out (decision 1859).
  const sizeLabel = /dimension.*\(\s*[WDHL]\s*[x\u00D7*]\s*[WDHL]\s*[x\u00D7*]\s*[WDHL]\s*\)/i;
  const sizeValue = /^\s*\d[^:]{3,60}$/;
  const dataSizes = new Map();
  dataObjects.forEach((values) => {
    const words = values.filter((value) => typeof value === "string" && value.length <= 200);
    const label = words.find((value) => sizeLabel.test(value));
    const size = words.find((value) => sizeValue.test(value) && /[x\u00D7]/i.test(value));
    if (!label || !size) { return; }
    const known = dataSizes.get(label);
    dataSizes.set(label, known === undefined || known === size ? size : null);
  });
  const sizeLines = Array.from(dataSizes).filter((entry) => entry[1]).slice(0, 10)
    .map((entry) => entry[0].replace(/\s+/g, " ").trim() + ": " + entry[1].replace(/\s+/g, " ").trim());
  const siteName = text(document.querySelector('meta[property="og:site_name"]'))
    || text(document.querySelector('meta[name="application-name"]'));
  // The page's own summary, where a paint color's page may give its hex or L*a*b* (decision 838).
  const metaDescription = text(document.querySelector('meta[name="description"]'))
    || text(document.querySelector('meta[property="og:description"]'));
  const squeeze = (value) => (value || "").replace(/\s+/g, " ").trim();
  const images = Array.from(document.images)
    .slice(0, 400)
    .map((image) => {
      // A lazy image not yet loaded keeps its address in data-src and data-srcset (the selection's photos, often).
      let url = image.currentSrc || image.getAttribute("src") || image.getAttribute("data-src") || "";
      // Split as HTML splits it: an address runs to the next space and may hold commas (decision 1857).
      const candidates = Array.from((image.getAttribute("srcset") || image.getAttribute("data-srcset") || "")
        .matchAll(/([^\s,](?:\S*[^\s,])?)(?:\s+([\d.]+[wxh]))?\s*(?:,|$)/g))
        .map((part) => [part[1], part[2]]);
      // The largest candidate, whatever the screen's scale chose: the photo a generation is made from.
      const size = (part) => parseFloat((part[1] || "1x").replace(/[wx]$/, "")) || 0;
      let declaredWidth = 0;
      if (candidates.length > 0) {
        const largest = candidates.reduce((best, part) => (size(part) > size(best) ? part : best));
        url = largest[0];
        if (/w$/.test(largest[1] || "")) { declaredWidth = size(largest); }
      }
      const width = image.naturalWidth || parseInt(image.getAttribute("width") || "0", 10) || 0;
      const height = image.naturalHeight || parseInt(image.getAttribute("height") || "0", 10) || 0;
      const read = { url: absolute(url), width: width, height: height, alt: image.getAttribute("alt") || "" };
      const figure = image.closest("figure");
      const figcaption = figure ? figure.querySelector("figcaption") : null;
      const caption = squeeze(figcaption ? figcaption.textContent : image.getAttribute("title"));
      if (caption) { read.caption = cut(caption, 300); }
      // Shown at a smaller size than it is, too: a gallery's photo at 352 of its 1,536 pixels (decision 1857).
      const side = Math.min(width, height);
      if (declaredWidth > 0 && (width === 0 || (side >= 300 && side < 600))) { read.declaredWidth = Math.round(declaredWidth); }
      if (image.closest('button, label, [role="radio"], [role="option"]')) { read.inControl = true; }
      return read;
    })
    .filter((image) => image.url);
  const openGraphImages = Array.from(document.querySelectorAll('meta[property="og:image"]'))
    .map((meta) => absolute(meta.getAttribute("content") || ""))
    .filter((value) => value);
  const visibleText = cut(document.body ? document.body.innerText : "", 100000);
  // The dimensions, specifications and details sections, read from the DOM even while collapsed, since innerText leaves
  // hidden text out (decisions 450 and 1090): each heading, tab or toggle named for them, and the panel it opens.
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
  // A toggle's words without the open and close marks some pages put in it ("Details + –").
  const toggleWords = (toggle) => (toggle.textContent || "").replace(/\s+/g, " ").trim()
    .replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "");
  const dimensionsName = /^(product |item |overall |size (and|&) )?(dimensions|measurements|specifications|specs|size)( (and|&) (specifications|care|materials|details|dimensions))?$/i;
  // Details panels come after the dimensions ones, since some storefronts put the size among the product's
  // details (decision 1090).
  const detailsName = /^(product |item )?details( (and|&) (dimensions|specifications|care|materials))?$/i;
  // Never a toggle in the site's navigation, header, footer, a dialog or a cookie banner, whose panels are menus.
  const chrome = 'nav, header, footer, [role="navigation"], [role="menu"], [role="menubar"], [role="dialog"], '
    + '[aria-modal="true"], [id*="cookie" i], [class*="cookie" i], [id*="consent" i], [class*="consent" i]';
  // The element a toggle opens: the first of its `aria-controls`, `data-target`, `data-bs-target` or in-page `href`
  // that is not the toggle itself, around it or inside it, since some pages give a Dimensions button and its collapsed
  // panel one ID; else a `summary`'s `details`; else the next element.
  const panelOf = (toggle) => {
    const names = ["aria-controls", "data-target", "data-bs-target", "href"]
      .map((attribute) => toggle.getAttribute(attribute) || "")
      .flatMap((value) => value.split(/\s+/))
      .filter((value) => value && (value.startsWith("#") || !value.includes("/")))
      .map((value) => value.replace(/^#/, ""))
      .filter((value) => value);
    for (const name of names) {
      let found = [];
      try { found = Array.from(document.querySelectorAll('[id="' + CSS.escape(name) + '"]')); } catch (error) { found = []; }
      const panel = found.find((element) => element !== toggle && !element.contains(toggle) && !toggle.contains(element));
      if (panel) { return panel; }
    }
    if (toggle.tagName === "SUMMARY") { return toggle.parentElement; }
    return toggle.nextElementSibling;
  };
  const panels = [];
  // Each toggle is tried on its own: one that throws is skipped, so the page is still read (decision 1093).
  const outsideChrome = (element) => { try { return !element.closest(chrome); } catch (error) { return false; } };
  const toggles = Array.from(document.querySelectorAll(
    "button, summary, h2, h3, h4, h5, [role=tab], [aria-controls], [aria-expanded]"))
    .filter(outsideChrome);
  [dimensionsName, detailsName].forEach((name) => {
    toggles.forEach((toggle) => {
      try {
        if (panels.length >= 6 || !name.test(toggleWords(toggle))) { return; }
        const panel = panelOf(toggle);
        if (!panel || ["BODY", "HTML", "MAIN"].includes(panel.tagName) || !outsideChrome(panel)) { return; }
        // A panel that holds the page's navigation or most of its text is not a product's section.
        if (panel.querySelector("nav, header, footer") || (panel.textContent || "").length > 20000) { return; }
        if (panels.some((other) => other === panel || other.contains(panel))) { return; }
        panels.push(panel);
      } catch (error) {
        // The toggle is skipped.
      }
    });
  });
  const detailsText = cut(panels.map(linesOf).concat(sizeLines).join("\n"), 100000);
  // The choice a person made on the page before sending it (decision 542): each checked control with its group's
  // name, and the text around the product's name, where pages spell out the selection.
  const labelText = (control) => {
    const label = control.labels && control.labels.length > 0 ? control.labels[0] : control.closest("label");
    if (label) {
      const words = squeeze(label.textContent);
      if (words) { return words; }
      const picture = label.querySelector("img[alt]");
      if (picture && squeeze(picture.getAttribute("alt"))) { return squeeze(picture.getAttribute("alt")); }
    }
    return squeeze(control.getAttribute("aria-label") || control.getAttribute("value"));
  };
  const groupName = (control) => {
    const group = control.closest('[role="radiogroup"], [role="listbox"]');
    if (group && squeeze(group.getAttribute("aria-label"))) { return squeeze(group.getAttribute("aria-label")); }
    const fieldset = control.closest("fieldset");
    const legend = fieldset ? fieldset.querySelector("legend") : null;
    if (legend && squeeze(legend.textContent)) { return squeeze(legend.textContent); }
    return squeeze(control.getAttribute("name"));
  };
  // Only the product's own controls (decision 554): those inside the form around its add-to-cart button, else inside
  // the nearest block around the `h1` that holds any; never one in a section showing other products, a checkbox or
  // toggle outside a named option group, a quantity, or a select still on its placeholder.
  const candidates = 'input[type="radio"]:checked, input[type="checkbox"]:checked, [role="radio"][aria-checked="true"], '
    + '[role="option"][aria-selected="true"], [aria-pressed="true"], select';
  const buysProduct = /\b(add to (cart|bag|basket)|buy (it )?now)\b/i;
  const otherProducts = /(you may also like|you might also like|related products|recommended|similar (items|products)|customers also|shop the (collection|look)|complete the look|pairs well|frequently bought|recently viewed)/i;
  const productHeading = document.querySelector("h1");
  // Whether a form stands apart from the product: in an aside, a dialog or the site's header or navigation, or in a
  // block headed as other products, unless the product's name stands there too. Many stores write the cart's drawer,
  // with products of its own to add, before the page's main part (decision 2027).
  const standsApart = (form) => {
    for (let node = form.parentElement; node && node !== document.body; node = node.parentElement) {
      if (productHeading && node.contains(productHeading)) { return false; }
      if (node.matches('aside, dialog, header, nav, footer, [role="dialog"], [aria-modal="true"]')) { return true; }
      const title = node.querySelector(":scope > h2, :scope > h3, :scope > h4");
      if (title && otherProducts.test(squeeze(title.textContent))) { return true; }
    }
    return false;
  };
  // How deep in the page the nearest block holding both the form and the product's name is.
  const nearness = (form) => {
    let node = form;
    while (node && !(productHeading && node.contains(productHeading))) { node = node.parentElement; }
    let depth = 0;
    for (; node; node = node.parentElement) { depth += 1; }
    return depth;
  };
  // Of the forms that buy something, the one nearest the product's name, the first of equals.
  const productForm = Array.from(document.querySelectorAll("form"))
    .filter((form) => Array.from(form.querySelectorAll('button, input[type="submit"], [role="button"]')).some((button) =>
      buysProduct.test(squeeze(button.textContent || button.getAttribute("value") || button.getAttribute("aria-label")))))
    .filter((form) => !standsApart(form))
    .reduce((best, form) => (best && nearness(best) >= nearness(form) ? best : form), null);
  let scope = productForm;
  if (!scope && productHeading) {
    for (let block = productHeading.parentElement; block; block = block.parentElement) {
      if (block.querySelector(candidates)) { scope = block; break; }
    }
  }
  if (!scope) { scope = document.body; }
  const showsOtherProducts = (control) => {
    for (let node = control.parentElement; node && node !== scope; node = node.parentElement) {
      if (node.tagName === "ASIDE") { return true; }
      const title = node.querySelector(":scope > h2, :scope > h3, :scope > h4");
      if (title && otherProducts.test(squeeze(title.textContent))) { return true; }
    }
    return false;
  };
  const namedGroup = (control) => {
    const fieldset = control.closest("fieldset");
    const legend = fieldset ? fieldset.querySelector("legend") : null;
    if (legend && squeeze(legend.textContent)) { return true; }
    const group = control.closest('[role="group"], [role="radiogroup"], [role="listbox"]');
    return Boolean(group && squeeze(group.getAttribute("aria-label")));
  };
  const quantity = /^(quantity|qty)\b/i;
  const placeholder = /^(-+|choose|select|pick)\b/i;
  const sortsReviews = /^(newest|oldest|highest|lowest|most (recent|helpful|relevant)|sort)\b/i;
  const ours = (control) => scope.contains(control) && !showsOtherProducts(control);
  const selectedControls = [];
  const addControl = (group, value) => {
    if (value && !sortsReviews.test(value) && selectedControls.length < 40) { selectedControls.push({ group: group, value: cut(value, 200) }); }
  };
  document.querySelectorAll('input[type="radio"]:checked, input[type="checkbox"]:checked').forEach((input) => {
    if (!ours(input) || (input.type === "checkbox" && !namedGroup(input))) { return; }
    addControl(groupName(input), labelText(input));
  });
  document.querySelectorAll('[role="radio"][aria-checked="true"], [role="option"][aria-selected="true"], [aria-pressed="true"]')
    .forEach((control) => {
      if (!ours(control)) { return; }
      if (control.getAttribute("aria-pressed") === "true" && !control.matches('[role="radio"], [role="option"]')
        && !namedGroup(control)) { return; }
      const picture = control.querySelector("img[alt]");
      const value = squeeze(control.getAttribute("aria-label") || control.textContent)
        || (picture ? squeeze(picture.getAttribute("alt")) : "");
      addControl(groupName(control), value);
    });
  document.querySelectorAll("select").forEach((select) => {
    if (!ours(select)) { return; }
    const option = select.options[select.selectedIndex];
    const label = select.labels && select.labels.length > 0 ? squeeze(select.labels[0].textContent) : "";
    const group = label || groupName(select);
    if (!option || quantity.test(group) || quantity.test(squeeze(select.getAttribute("name")))) { return; }
    const value = squeeze(option.textContent);
    if (option.disabled || option.value === "" || placeholder.test(value)) { return; }
    addControl(group, value);
  });
  let titleBlockText = "";
  const heading = document.querySelector("h1");
  if (heading) {
    let block = heading.parentElement;
    for (let level = 0; block && level < 3; level += 1, block = block.parentElement) {
      const lines = linesOf(block);
      if (lines.split("\n").length >= 3) { titleBlockText = cut(lines, 2000); break; }
    }
  }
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
    selectedControls: selectedControls,
  };
  if (titleBlockText) { result.titleBlockText = titleBlockText; }
  if (loadedModels.length > 0) { result.loadedModels = loadedModels; }
  if (cylindoViewers.length > 0) { result.cylindoViewers = cylindoViewers; }
  if (viewerPage) { result.viewerPage = cut(viewerPage, 2000); }
  if (siteName) { result.siteName = cut(siteName, 200); }
  if (metaDescription) { result.metaDescription = cut(metaDescription, 1000); }
  if (canonical && canonical.getAttribute("href")) { result.canonicalURL = absolute(canonical.getAttribute("href")); }
  return JSON.stringify(result, (key, value) => (typeof value === "string" ? wellFormed(value) : value));
})();
