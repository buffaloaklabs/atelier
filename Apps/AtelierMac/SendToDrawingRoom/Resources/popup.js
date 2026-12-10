// Send to Drawing Room's popup (decision 504). It runs only when the owner clicks the toolbar button: it reads the
// active tab with Drawing Room's own reading script, `ExtractProductPage.js` (decision 500), hands the page to the
// extension's native handler, which writes it to Drawing Room's waiting list, and says what was sent. It makes no
// network request and reads nothing else Safari keeps.
"use strict";

const status = document.getElementById("status");

function show(text, kind) {
  status.textContent = text;
  status.className = kind || "";
}

// Safari may hide a tab's address until the extension is allowed on its site, so the popup never judges the address
// itself: the injection runs, `activeTab` decides, and the native handler refuses a page whose address is not a web
// page's. "Reads only web pages" is said only when Safari refuses the injection (decision 511, unverified until the
// owner's hand check).
async function send() {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  if (!tab) {
    show("There is no page to send. Open a product page, then click Send to Drawing Room.", "failed");
    return;
  }
  let results;
  try {
    results = await browser.scripting.executeScript({ target: { tabId: tab.id }, files: ["ExtractProductPage.js"] });
  } catch (error) {
    show("Drawing Room reads only web pages, and Safari did not let it read this one.", "failed");
    return;
  }
  const page = results && results[0] ? results[0].result : null;
  if (typeof page !== "string") {
    show("Safari did not let Send to Drawing Room read this page.", "failed");
    return;
  }
  let reply;
  try {
    reply = await browser.runtime.sendNativeMessage("application.id", { page: page });
  } catch (error) {
    show("Drawing Room could not keep this page: " + String(error && error.message ? error.message : error), "failed");
    return;
  }
  if (reply && typeof reply.message === "string") {
    show(reply.message);
  } else {
    const reason = reply && typeof reply.error === "string" ? reply.error : "it gave no answer.";
    show("Drawing Room could not keep this page: " + reason, "failed");
  }
}

send();
