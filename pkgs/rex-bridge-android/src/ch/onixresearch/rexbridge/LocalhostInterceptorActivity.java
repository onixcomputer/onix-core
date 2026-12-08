package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.widget.Toast;

import java.util.List;

public final class LocalhostInterceptorActivity extends Activity {

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent intent = getIntent();
        final Uri uri = intent != null ? intent.getData() : null;
        if (uri == null) {
            finish();
            return;
        }

        final String scheme = uri.getScheme() != null ? uri.getScheme().toLowerCase() : "";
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
                final String targetUrl = resolvePortMeshUrl(snap, port, suffix);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        ChompyLauncher.openUrlInBrowser(LocalhostInterceptorActivity.this, targetUrl);
                        finish();
                    }
                });
            }
        });
    }

    private void handleRexMeshUri(Uri uri) {
        String baseUrl = BridgePrefs.getActiveUrl(this);
        String host = uri.getHost();
        List<String> segs = uri.getPathSegments();
        String rewritten;

        if (host != null && host.matches("\\d+")) {
            // rex-mesh://3000/foo -> resolve port via fleet
            final int port = Integer.parseInt(host);
            final String suffix = buildPathAndQuery(uri);
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(LocalhostInterceptorActivity.this);
                    if (snap == null) snap = FleetClient.getCachedSnapshot(LocalhostInterceptorActivity.this);
                    final String target = resolvePortMeshUrl(snap, port, suffix);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            ChompyLauncher.openUrlInBrowser(LocalhostInterceptorActivity.this, target);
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
        } else {
            rewritten = baseUrl + "/";
        }

        ChompyLauncher.openUrlInBrowser(this, rewritten);
        finish();
    }

    private String resolvePortMeshUrl(FleetModels.FleetSnapshot snap, int port, String suffix) {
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
                if (best.tailnetUrl != null && best.tailnetUrl.startsWith("https://")) {
                    String prefix = best.tailnetUrl;
                    while (prefix.endsWith("/")) {
                        prefix = prefix.substring(0, prefix.length() - 1);
                    }
                    return prefix + suffix;
                }
                return baseUrl + "/p/" + best.host + "/" + port + suffix;
            }
        }

        return baseUrl + "/p/local/" + port + suffix;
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
