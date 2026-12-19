{{flutter_js}}
{{flutter_build_config}}

// G04Passwort: no font downloads from Google (privacy). Glyphs that the
// bundled fonts (Roboto, Roboto Mono) lack are not fetched from
// fonts.gstatic.com – the fallback URL points to a local folder.
_flutter.loader.load({
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
  config: {
    fontFallbackBaseUrl: 'assets/fonts/fallback/',
  },
});
