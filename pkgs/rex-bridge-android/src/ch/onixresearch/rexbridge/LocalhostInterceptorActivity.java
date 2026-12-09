package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.widget.Toast;

import java.util.List;
import java.util.Locale;

public final class LocalhostInterceptorActivity extends Activity {

    private static final class ResolvedTarget {
        final String title;
        final String url;

        ResolvedTarget(String title, String url) {
            this.title = title;
            this.url = url;
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent intent = getIntent();
        final Uri uri = intent != null ? intent.getData() : null;
        if (uri == null) {
            finish();
            return;
        }

        final String scheme = uri.getScheme() != null ? uri.getScheme().toLowerCase(Locale.US) : "";
        if ("rex-mesh".equals(scheme)) {
            handleRexMeshUri(uri);
            return;
        }

        final int port = uri.getPort();
        if (port <= 0) {
            Toast.makeText(this, "No port specified in " + uri, Toast.LENGTH_SHORT).show();
            finish();
            return;
        }

        final String suffix = buildPathAndQuery(uri);

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(LocalhostInterceptorActivity.this);
                if (snap == null) {
                    snap = FleetClient.getCachedSnapshot(LocalhostInterceptorActivity.this);
                }
                final ResolvedTarget target = resolvePortMeshTarget(snap, port, suffix);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed()) return;
                        openInWebAppOrFallback(target.title, target.url);
                        finish();
                    }
                });
            }
        });
    }

    private void handleRexMeshUri(Uri uri) {
        String baseUrl = BridgePrefs.getActiveUrl(this);
        while (baseUrl.endsWith("/")) {
            baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
        }
        String host = uri.getHost();
        List<String> segs = uri.getPathSegments();
        String rewritten;
        String title;

        if (host != null && host.matches("\\d{1,5}")) {
            // rex-mesh://3000/foo -> resolve port via fleet
            final int port;
            try {
                port = Integer.parseInt(host);
            } catch (NumberFormatException e) {
                finish();
                return;
            }
            if (port < 1 || port > 65535) {
                finish();
                return;
            }
            final String suffix = buildPathAndQuery(uri);
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(LocalhostInterceptorActivity.this);
                    if (snap == null) snap = FleetClient.getCachedSnapshot(LocalhostInterceptorActivity.this);
                    final ResolvedTarget target = resolvePortMeshTarget(snap, port, suffix);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            if (isFinishing() || isDestroyed()) return;
                            openInWebAppOrFallback(target.title, target.url);
                            finish();
                        }
                    });
                }
            });
            return;
        }

        if (host != null && !host.isEmpty() && segs != null && !segs.isEmpty() && segs.get(0).matches("\\d+")) {
            // rex-mesh://<host>/<port>/optional/path
            String portStr = segs.get(0);
            StringBuilder pathBuilder = new StringBuilder();
            for (int i = 1; i < segs.size(); i++) {
                pathBuilder.append('/').append(segs.get(i));
            }
            if (pathBuilder.length() == 0) pathBuilder.append('/');
            if (uri.getEncodedQuery() != null) {
                pathBuilder.append('?').append(uri.getEncodedQuery());
            }
            if (uri.getEncodedFragment() != null) {
                pathBuilder.append('#').append(uri.getEncodedFragment());
            }
            rewritten = baseUrl + "/p/" + host + "/" + portStr + pathBuilder;
            title = host + ":" + portStr;
        } else {
            rewritten = baseUrl + "/";
            title = "Rex Fleet";
        }

        openInWebAppOrFallback(title, rewritten);
        finish();
    }

    private void openInWebAppOrFallback(String title, String url) {
        if (url == null || url.trim().isEmpty()) return;
        try {
            WebAppWindowActivity.launch(this, title, url, null);
        } catch (Exception ignored) {
            ChompyLauncher.openUrlInBrowser(this, url);
        }
    }

    private ResolvedTarget resolvePortMeshTarget(FleetModels.FleetSnapshot snap, int port, String suffix) {
        String baseUrl = (snap != null && snap.tailnetUrl != null && snap.tailnetUrl.startsWith("https://"))
                ? snap.tailnetUrl
                : (snap != null && snap.activeBaseUrl != null ? snap.activeBaseUrl : BridgePrefs.getActiveUrl(this));
        while (baseUrl.endsWith("/")) {
            baseUrl = baseUrl.substring(0, baseUrl.length() - 1);
        }

        if (snap != null) {
            FleetModels.PortEntry best = null;
            for (FleetModels.PortEntry p : snap.ports) {
                if (p.port == port) {
                    if (best == null || "local".equalsIgnoreCase(p.host) || "britton-desktop".equalsIgnoreCase(p.host)) {
                        best = p;
                    }
                }
            }
            if (best != null) {
                String label = (best.process != null && !best.process.trim().isEmpty())
                        ? (best.process.trim() + " · :" + port)
                        : (best.host + ":" + port);
                if (best.tailnetUrl != null && best.tailnetUrl.startsWith("https://")) {
                    String prefix = best.tailnetUrl;
                    while (prefix.endsWith("/")) {
                        prefix = prefix.substring(0, prefix.length() - 1);
                    }
                    return new ResolvedTarget(label, prefix + suffix);
                }
                return new ResolvedTarget(label, baseUrl + "/p/" + best.host + "/" + port + suffix);
            }
        }

        return new ResolvedTarget("localhost:" + port, baseUrl + "/p/local/" + port + suffix);
    }

    private static String buildPathAndQuery(Uri uri) {
        String path = uri.getEncodedPath();
        if (path == null || path.isEmpty()) {
            path = "/";
        } else if (!path.startsWith("/")) {
            path = "/" + path;
        }
        StringBuilder sb = new StringBuilder(path);
        if (uri.getEncodedQuery() != null && !uri.getEncodedQuery().isEmpty()) {
            sb.append('?').append(uri.getEncodedQuery());
        }
        if (uri.getEncodedFragment() != null && !uri.getEncodedFragment().isEmpty()) {
            sb.append('#').append(uri.getEncodedFragment());
        }
        return sb.toString();
    }
}
