import java.awt.image.BufferedImage;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import javax.imageio.ImageIO;

/**
 * Pure-JDK pixel-level visual auditor for Wayland/Niri desktop screenshots.
 *
 * Usage:
 *   java DesktopVisualAudit [--strict] <pngPath> <logicalWidth> <logicalHeight> <scale> <barThicknessLogical> <expectFlushTopBar>
 */
public final class DesktopVisualAudit {

    private static final class Cluster {
        final int startX;
        final int endX;

        Cluster(int startX, int endX) {
            this.startX = startX;
            this.endX = endX;
        }

        int width() {
            return endX - startX + 1;
        }
    }

    private DesktopVisualAudit() {}

    public static void main(String[] args) {
        boolean strict = false;
        List<String> pos = new ArrayList<>();
        for (String arg : args) {
            if ("--strict".equals(arg)) {
                strict = true;
            } else {
                pos.add(arg);
            }
        }

        if (pos.size() != 6) {
            System.err.println(
                "Usage: java DesktopVisualAudit [--strict] <pngPath> <logicalWidth> <logicalHeight> <scale> <barThicknessLogical> <expectFlushTopBar:true|false>"
            );
            System.exit(2);
        }

        String pngPath = pos.get(0);
        int logicalWidth;
        int logicalHeight;
        double scale;
        double barThicknessLogical;
        boolean expectFlushTopBar;
        try {
            logicalWidth = Integer.parseInt(pos.get(1));
            logicalHeight = Integer.parseInt(pos.get(2));
            scale = Double.parseDouble(pos.get(3));
            barThicknessLogical = Double.parseDouble(pos.get(4));
            expectFlushTopBar = Boolean.parseBoolean(pos.get(5));
        } catch (NumberFormatException e) {
            System.err.println("Invalid numeric argument: " + e.getMessage());
            System.exit(2);
            return;
        }

        if (logicalWidth <= 0 || logicalHeight <= 0 || scale <= 0.0 || barThicknessLogical <= 0.0) {
            System.err.println("Dimensions, scale, and barThicknessLogical must be positive.");
            System.exit(2);
        }

        File pngFile = new File(pngPath);
        if (!pngFile.isFile()) {
            System.err.println("PNG file not found: " + pngPath);
            System.exit(2);
        }

        BufferedImage img;
        try {
            img = ImageIO.read(pngFile);
        } catch (IOException e) {
            System.err.println("Failed to read PNG: " + e.getMessage());
            System.exit(2);
            return;
        }

        if (img == null) {
            System.err.println("Unsupported or corrupt image file: " + pngPath);
            System.exit(2);
            return;
        }

        int width = img.getWidth();
        int height = img.getHeight();
        List<String> violations = new ArrayList<>();

        // 1. Physical dimension sanity against logical * scale (allow <= 4px fractional rounding).
        int expectedW = (int) Math.round(logicalWidth * scale);
        int expectedH = (int) Math.round(logicalHeight * scale);
        if (Math.abs(width - expectedW) > 4 || Math.abs(height - expectedH) > 4) {
            violations.add(
                String.format(
                    Locale.ROOT,
                    "dimension_mismatch: got %dx%d, expected ~%dx%d (logical %dx%d @ %.2fx)",
                    width,
                    height,
                    expectedW,
                    expectedH,
                    logicalWidth,
                    logicalHeight,
                    scale
                )
            );
        }

        // 2. Non-blank / luminance entropy check across full frame.
        int stepX = Math.max(1, width / 160);
        int stepY = Math.max(1, height / 90);
        double sumLuma = 0.0;
        double sumLumaSq = 0.0;
        double minLuma = 255.0;
        double maxLuma = 0.0;
        long sampleCount = 0;
        boolean[] colorBuckets = new boolean[4096];
        int distinctBuckets = 0;

        for (int y = 0; y < height; y += stepY) {
            for (int x = 0; x < width; x += stepX) {
                int rgb = img.getRGB(x, y);
                int r = (rgb >> 16) & 0xFF;
                int g = (rgb >> 8) & 0xFF;
                int b = rgb & 0xFF;
                double luma = luminance(r, g, b);
                sumLuma += luma;
                sumLumaSq += luma * luma;
                if (luma < minLuma) {
                    minLuma = luma;
                }
                if (luma > maxLuma) {
                    maxLuma = luma;
                }
                sampleCount++;
                int bucket = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
                if (!colorBuckets[bucket]) {
                    colorBuckets[bucket] = true;
                    distinctBuckets++;
                }
            }
        }

        double meanLuma = sampleCount > 0 ? sumLuma / sampleCount : 0.0;
        double variance = sampleCount > 0 ? Math.max(0.0, (sumLumaSq / sampleCount) - (meanLuma * meanLuma)) : 0.0;
        double lumaStddev = Math.sqrt(variance);
        boolean blankFrame = sampleCount == 0 || (maxLuma - minLuma) < 10.0 || lumaStddev < 2.0 || distinctBuckets < 4;
        if (blankFrame) {
            violations.add(
                String.format(
                    Locale.ROOT,
                    "blank_frame: luma_range=%.1f stddev=%.2f distinct_colors=%d",
                    (maxLuma - minLuma),
                    lumaStddev,
                    distinctBuckets
                )
            );
        }

        // 3. Top-bar section collision detection.
        int barPx = (int) Math.round(barThicknessLogical * scale);
        int yStart = Math.max(0, (int) Math.round(4.0 * scale));
        int yEnd = Math.min(height - 1, (int) Math.round((barThicknessLogical - 4.0) * scale));
        if (yEnd <= yStart) {
            yStart = 0;
            yEnd = Math.min(height - 1, Math.max(1, barPx - 1));
        }

        // Estimate uniform bar background RGB from the lower-luminance band (5th..35th percentile)
        // of bar pixels, which reliably lands on the empty bar background even on crowded bars.
        int barBandH = yEnd - yStart + 1;
        int bgSampleStrideX = Math.max(1, width / 640);
        int bgSampleCap = ((width + bgSampleStrideX - 1) / bgSampleStrideX) * barBandH;
        long[] packedPixels = new long[bgSampleCap];
        int pCount = 0;
        for (int y = yStart; y <= yEnd; y++) {
            for (int x = 0; x < width; x += bgSampleStrideX) {
                int rgb = img.getRGB(x, y);
                int r = (rgb >> 16) & 0xFF;
                int g = (rgb >> 8) & 0xFF;
                int b = rgb & 0xFF;
                int lumaInt = (int) Math.round(luminance(r, g, b) * 10.0);
                packedPixels[pCount++] = (((long) lumaInt) << 24) | (rgb & 0xFFFFFFL);
            }
        }
        Arrays.sort(packedPixels, 0, pCount);
        int loIdx = Math.max(0, (int) (pCount * 0.05));
        int hiIdx = Math.max(loIdx + 1, (int) (pCount * 0.35));
        int bandCount = hiIdx - loIdx;
        int[] rs = new int[bandCount];
        int[] gs = new int[bandCount];
        int[] bs = new int[bandCount];
        for (int i = 0; i < bandCount; i++) {
            int rgb = (int) (packedPixels[loIdx + i] & 0xFFFFFFL);
            rs[i] = (rgb >> 16) & 0xFF;
            gs[i] = (rgb >> 8) & 0xFF;
            bs[i] = rgb & 0xFF;
        }
        Arrays.sort(rs);
        Arrays.sort(gs);
        Arrays.sort(bs);
        int bgR = rs[bandCount / 2];
        int bgG = gs[bandCount / 2];
        int bgB = bs[bandCount / 2];

        // Mark horizontal columns as occupied when pixels deviate from bar background.
        final int colorDiffThreshold = 14;
        final int minOccupiedPixelsPerCol = Math.max(2, (int) Math.round(2.0 * scale));
        boolean[] occupied = new boolean[width];
        for (int x = 0; x < width; x++) {
            int diffPixels = 0;
            for (int y = yStart; y <= yEnd; y++) {
                int rgb = img.getRGB(x, y);
                int dr = Math.abs(((rgb >> 16) & 0xFF) - bgR);
                int dg = Math.abs(((rgb >> 8) & 0xFF) - bgG);
                int db = Math.abs((rgb & 0xFF) - bgB);
                int maxDiff = Math.max(dr, Math.max(dg, db));
                if (maxDiff > colorDiffThreshold) {
                    diffPixels++;
                    if (diffPixels >= minOccupiedPixelsPerCol) {
                        occupied[x] = true;
                        break;
                    }
                }
            }
        }

        // Cluster occupied columns bridging small intra-widget gaps (< 28 * scale px).
        int bridgeGapPx = (int) Math.round(28.0 * scale);
        int minRequiredGapPx = (int) Math.round(18.0 * scale);
        List<Cluster> clusters = buildClusters(occupied, bridgeGapPx);

        // Also compute raw gaps (bridging only tiny < 6*scale glyph kerning) to accurately measure
        // exact unoccupied gap widths separating start <-> center and center <-> end.
        int centerZoneLo = (int) Math.round(width * 0.35);
        int centerZoneHi = (int) Math.round(width * 0.65);
        int centerMid = width / 2;

        // Locate the cluster containing or nearest to the center band [0.35W, 0.65W].
        int centerClusterIdx = -1;
        for (int i = 0; i < clusters.size(); i++) {
            Cluster c = clusters.get(i);
            if (c.startX <= centerMid && c.endX >= centerMid) {
                centerClusterIdx = i;
                break;
            }
        }
        if (centerClusterIdx < 0) {
            int bestDist = Integer.MAX_VALUE;
            for (int i = 0; i < clusters.size(); i++) {
                Cluster c = clusters.get(i);
                if (c.endX >= centerZoneLo && c.startX <= centerZoneHi) {
                    int mid = (c.startX + c.endX) / 2;
                    int dist = Math.abs(mid - centerMid);
                    if (dist < bestDist) {
                        bestDist = dist;
                        centerClusterIdx = i;
                    }
                }
            }
        }

        boolean startCenterCollision = false;
        boolean centerEndCollision = false;
        int startCenterGapPx = 0;
        int centerEndGapPx = 0;

        if (centerClusterIdx >= 0) {
            Cluster centerCluster = clusters.get(centerClusterIdx);

            // If the center cluster extends all the way into the far-left start edge (< 0.15W),
            // start and center have collided into a single merged cluster.
            if (centerCluster.startX < (int) Math.round(width * 0.15)) {
                startCenterCollision = true;
                startCenterGapPx = maxZeroRunInRange(
                    occupied,
                    (int) Math.round(width * 0.15),
                    Math.min(centerMid, width - 1)
                );
            } else if (centerClusterIdx > 0) {
                Cluster leftNeighbor = clusters.get(centerClusterIdx - 1);
                startCenterGapPx = Math.max(0, centerCluster.startX - leftNeighbor.endX - 1);
                if (startCenterGapPx < minRequiredGapPx) {
                    startCenterCollision = true;
                }
            } else {
                // No start cluster to the left of center (acceptable only if left side is empty).
                startCenterGapPx = centerCluster.startX;
            }

            // If the center cluster extends all the way into the far-right end edge (> 0.85W),
            // center and end have collided into a single merged cluster.
            if (centerCluster.endX > (int) Math.round(width * 0.85)) {
                centerEndCollision = true;
                centerEndGapPx = maxZeroRunInRange(
                    occupied,
                    Math.max(0, centerMid),
                    (int) Math.round(width * 0.85)
                );
            } else if (centerClusterIdx + 1 < clusters.size()) {
                Cluster rightNeighbor = clusters.get(centerClusterIdx + 1);
                centerEndGapPx = Math.max(0, rightNeighbor.startX - centerCluster.endX - 1);
                if (centerEndGapPx < minRequiredGapPx) {
                    centerEndCollision = true;
                }
            } else {
                // No end cluster to the right of center.
                centerEndGapPx = (width - 1) - centerCluster.endX;
            }
        } else {
            // No cluster found in the center band; check if a single giant cluster spans start..end.
            for (Cluster c : clusters) {
                if (c.startX < (int) Math.round(width * 0.20) && c.endX > (int) Math.round(width * 0.80)) {
                    startCenterCollision = true;
                    centerEndCollision = true;
                }
            }
        }

        // Secondary fine-grained check: if center cluster merged with end (or start), also verify
        // whether raw unoccupied gap in [0.50W, 0.85W] (or [0.15W, 0.50W]) is actually >= minRequiredGapPx
        // in case a legitimately narrow gap between 18*scale and 28*scale was bridged by bridgeGapPx.
        if (centerEndCollision && centerEndGapPx >= minRequiredGapPx) {
            centerEndCollision = false;
        }
        if (startCenterCollision && startCenterGapPx >= minRequiredGapPx) {
            startCenterCollision = false;
        }

        boolean barCollision = startCenterCollision || centerEndCollision;
        if (startCenterCollision) {
            violations.add(
                String.format(
                    Locale.ROOT,
                    "bar_collision_start_center: start<->center gap %dpx < required %dpx (18*scale)",
                    startCenterGapPx,
                    minRequiredGapPx
                )
            );
        }
        if (centerEndCollision) {
            violations.add(
                String.format(
                    Locale.ROOT,
                    "bar_collision_center_end: center<->end gap %dpx < required %dpx (18*scale)",
                    centerEndGapPx,
                    minRequiredGapPx
                )
            );
        }

        // 4. Flush bar corner-ear detector.
        boolean cornerEarArtifact = false;
        double leftCornerDrop = 0.0;
        double rightCornerDrop = 0.0;
        if (expectFlushTopBar) {
            int cornerSize = Math.max(4, (int) Math.round(10.0 * scale));
            int yBelowStart = Math.min(height - 1, barPx);
            int yBelowEnd = Math.min(height - 1, yBelowStart + cornerSize - 1);
            int refLo = Math.min(width - 1, (int) Math.round(24.0 * scale));
            int refHi = Math.min(width - 1, (int) Math.round(36.0 * scale));

            if (yBelowEnd > yBelowStart && refHi > refLo && width > cornerSize * 4) {
                // Upper-left corner triangle directly below the flush bar (dx + dy < cornerSize)
                double leftCornerLuma = meanTriangleLuma(img, 0, yBelowStart, cornerSize, true, width, height);
                double leftRefLuma = meanRectLuma(img, refLo, yBelowStart, refHi, yBelowEnd);
                leftCornerDrop = leftRefLuma - leftCornerLuma;

                // Upper-right corner triangle directly below the flush bar
                double rightCornerLuma = meanTriangleLuma(img, width - cornerSize, yBelowStart, cornerSize, false, width, height);
                double rightRefLuma = meanRectLuma(img, width - 1 - refHi, yBelowStart, width - 1 - refLo, yBelowEnd);
                rightCornerDrop = rightRefLuma - rightCornerLuma;

                // Sample the innermost corner tip (3x3 px) directly below the bar edge to confirm
                // dark bar-like overhang pixels rather than a bright wallpaper gradient.
                int tipSize = Math.max(2, Math.min(cornerSize / 3, (int) Math.round(3.0 * scale)));
                double barBgLuma = luminance(bgR, bgG, bgB);
                double leftTipLuma = meanRectLuma(img, 0, yBelowStart, Math.min(width - 1, tipSize - 1), Math.min(height - 1, yBelowStart + tipSize - 1));
                double rightTipLuma = meanRectLuma(img, Math.max(0, width - tipSize), yBelowStart, width - 1, Math.min(height - 1, yBelowStart + tipSize - 1));

                boolean leftEar = leftCornerDrop > 35.0 && leftTipLuma < (barBgLuma + 55.0);
                boolean rightEar = rightCornerDrop > 35.0 && rightTipLuma < (barBgLuma + 55.0);
                if (leftEar || rightEar) {
                    cornerEarArtifact = true;
                    violations.add(
                        String.format(
                            Locale.ROOT,
                            "corner_ear_artifact: flush bar overhang detected (left_drop=%.1f left_tip=%.1f, right_drop=%.1f right_tip=%.1f)",
                            leftCornerDrop,
                            leftTipLuma,
                            rightCornerDrop,
                            rightTipLuma
                        )
                    );
                }
            }
        }

        // Emit clean JSON report.
        StringBuilder sb = new StringBuilder();
        sb.append('{');
        sb.append("\"output_png\":\"").append(jsonEscape(pngPath)).append("\",");
        sb.append("\"width\":").append(width).append(',');
        sb.append("\"height\":").append(height).append(',');
        sb.append("\"logical_width\":").append(logicalWidth).append(',');
        sb.append("\"logical_height\":").append(logicalHeight).append(',');
        sb.append("\"scale\":").append(String.format(Locale.ROOT, "%.2f", scale)).append(',');
        sb.append("\"bar_thickness_px\":").append(barPx).append(',');
        sb.append("\"bar_bg_rgb\":[").append(bgR).append(',').append(bgG).append(',').append(bgB).append("],");
        sb.append("\"bar_clusters\":[");
        for (int i = 0; i < clusters.size(); i++) {
            if (i > 0) {
                sb.append(',');
            }
            Cluster c = clusters.get(i);
            sb.append("{\"start_x\":").append(c.startX)
              .append(",\"end_x\":").append(c.endX)
              .append(",\"width_px\":").append(c.width())
              .append('}');
        }
        sb.append("],");
        sb.append("\"bar_collision\":").append(barCollision).append(',');
        sb.append("\"start_center_gap_px\":").append(startCenterGapPx).append(',');
        sb.append("\"center_end_gap_px\":").append(centerEndGapPx).append(',');
        sb.append("\"min_required_gap_px\":").append(minRequiredGapPx).append(',');
        sb.append("\"corner_ear_artifact\":").append(cornerEarArtifact).append(',');
        sb.append("\"left_corner_luma_drop\":").append(String.format(Locale.ROOT, "%.1f", leftCornerDrop)).append(',');
        sb.append("\"right_corner_luma_drop\":").append(String.format(Locale.ROOT, "%.1f", rightCornerDrop)).append(',');
        sb.append("\"blank_frame\":").append(blankFrame).append(',');
        sb.append("\"luma_stddev\":").append(String.format(Locale.ROOT, "%.2f", lumaStddev)).append(',');
        sb.append("\"violations\":[");
        for (int i = 0; i < violations.size(); i++) {
            if (i > 0) {
                sb.append(',');
            }
            sb.append('"').append(jsonEscape(violations.get(i))).append('"');
        }
        sb.append("]}");
        System.out.println(sb.toString());

        if (strict && !violations.isEmpty()) {
            System.exit(1);
        }
    }

    private static List<Cluster> buildClusters(boolean[] occupied, int bridgeGapPx) {
        List<Cluster> raw = new ArrayList<>();
        int n = occupied.length;
        int x = 0;
        while (x < n) {
            if (!occupied[x]) {
                x++;
                continue;
            }
            int start = x;
            while (x < n && occupied[x]) {
                x++;
            }
            int end = x - 1;
            if (!raw.isEmpty()) {
                Cluster prev = raw.get(raw.size() - 1);
                int gap = start - prev.endX - 1;
                if (gap < bridgeGapPx) {
                    raw.set(raw.size() - 1, new Cluster(prev.startX, end));
                    continue;
                }
            }
            raw.add(new Cluster(start, end));
        }
        return raw;
    }

    private static int maxZeroRunInRange(boolean[] occupied, int fromX, int toX) {
        int lo = Math.max(0, fromX);
        int hi = Math.min(occupied.length - 1, toX);
        int best = 0;
        int cur = 0;
        for (int x = lo; x <= hi; x++) {
            if (!occupied[x]) {
                cur++;
                if (cur > best) {
                    best = cur;
                }
            } else {
                cur = 0;
            }
        }
        return best;
    }

    private static double meanTriangleLuma(
        BufferedImage img,
        int originX,
        int originY,
        int size,
        boolean topLeft,
        int width,
        int height
    ) {
        double sum = 0.0;
        int count = 0;
        for (int dy = 0; dy < size; dy++) {
            int y = originY + dy;
            if (y < 0 || y >= height) {
                continue;
            }
            for (int dx = 0; dx < size; dx++) {
                boolean inside = topLeft ? (dx + dy < size) : ((size - 1 - dx) + dy < size);
                if (!inside) {
                    continue;
                }
                int x = originX + dx;
                if (x < 0 || x >= width) {
                    continue;
                }
                int rgb = img.getRGB(x, y);
                sum += luminance((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
                count++;
            }
        }
        return count > 0 ? sum / count : 0.0;
    }

    private static double meanRectLuma(BufferedImage img, int x0, int y0, int x1, int y1) {
        double sum = 0.0;
        int count = 0;
        for (int y = y0; y <= y1; y++) {
            for (int x = x0; x <= x1; x++) {
                int rgb = img.getRGB(x, y);
                sum += luminance((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
                count++;
            }
        }
        return count > 0 ? sum / count : 0.0;
    }

    private static double luminance(int r, int g, int b) {
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }

    private static String jsonEscape(String s) {
        StringBuilder out = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char ch = s.charAt(i);
            switch (ch) {
                case '\\':
                    out.append("\\\\");
                    break;
                case '"':
                    out.append("\\\"");
                    break;
                case '\n':
                    out.append("\\n");
                    break;
                case '\r':
                    out.append("\\r");
                    break;
                case '\t':
                    out.append("\\t");
                    break;
                default:
                    if (ch < 0x20) {
                        out.append(String.format(Locale.ROOT, "\\u%04x", (int) ch));
                    } else {
                        out.append(ch);
                    }
            }
        }
        return out.toString();
    }
}
