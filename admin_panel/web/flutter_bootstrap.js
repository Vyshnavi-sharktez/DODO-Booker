{{flutter_js}}
{{flutter_build_config}}

// Auto-reload when a new service worker takes control (new deployment detected).
// hadController guards against reloading on first install (no previous controller).
// reloading guards against an infinite reload loop.
(function () {
  if (!('serviceWorker' in navigator)) return;
  var hadController = !!navigator.serviceWorker.controller;
  var reloading = false;
  navigator.serviceWorker.addEventListener('controllerchange', function () {
    if (reloading) return;
    if (!hadController) { hadController = true; return; }
    reloading = true;
    window.location.reload();
  });
}());

_flutter.loader.load({
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
});
