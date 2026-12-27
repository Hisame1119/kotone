{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings: the generated self-unregistering service worker
// must not be re-registered on every load. The stub file stays in the build
// output so existing registrations can update and unregister themselves.
// CanvasKit comes from the shipped copy (build with --no-web-resources-cdn),
// never from a third-party CDN.
_flutter.loader.load();
