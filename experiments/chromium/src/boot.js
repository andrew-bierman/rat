// The fragment stays in the browser. Start the authorized history request while React loads.
(() => {
  const token = window.location.hash.slice(1);
  if (!token) return;
  window.ratInitialSnapshot = fetch("/messages", {
    headers: { Authorization: "Bearer " + token },
  }).catch(() => undefined);
})();
