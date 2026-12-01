// Linear redirects here after consent. Inside ASWebAuthenticationSession the
// app captures this https URL before the page loads. When it does not (an
// external browser, or an OS without https callbacks), forward the result to
// the app's custom scheme. Only the OAuth response parameters are passed on.
(function () {
  "use strict";

  var APP_CALLBACK = "com.pmdroid.linui://oauth/callback";
  var FORWARDED = ["code", "state", "error", "error_description"];

  var incoming = new URLSearchParams(window.location.search);
  var outgoing = new URLSearchParams();
  FORWARDED.forEach(function (name) {
    var value = incoming.get(name);
    if (value !== null) {
      outgoing.set(name, value);
    }
  });

  // Keep the authorization code out of the address bar and browser history.
  if (window.history && window.history.replaceState) {
    window.history.replaceState(null, "", window.location.pathname);
  }

  var status = document.getElementById("status");
  var link = document.getElementById("open-app");

  var complete = outgoing.has("state") && (outgoing.has("code") || outgoing.has("error"));
  if (!complete) {
    status.textContent = "This page finishes signing in to LinUI. Start sign-in from the app.";
    return;
  }

  var target = APP_CALLBACK + "?" + outgoing.toString();
  link.href = target;
  link.hidden = false;
  status.textContent = outgoing.has("error")
    ? "Linear did not authorize LinUI. Returning to the app."
    : "Returning to LinUI. If nothing happens, open the app with the link below.";
  window.location.replace(target);
})();
