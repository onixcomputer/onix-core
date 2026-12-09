package ch.onixresearch.rexbridge;

import android.Manifest;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.AlarmClock;
import android.provider.ContactsContract;
import android.provider.MediaStore;
import android.provider.Settings;
import android.telephony.PhoneNumberUtils;

import java.math.BigInteger;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Instant offline-first Raycast-class Spotlight search engine:
 * fuzzy app ranking, recursive-descent calculator / base / unit / UTC evaluator,
 * quick system actions (including real flashlight toggle), contacts, and recent media/screenshots.
 */
public final class SpotlightEngine {

    public enum Kind {
        CALC,
        CONTACT,
        FILE,
        QUICK_ACTION
    }

    public static final class Result {
        public final Kind kind;
        public final String title;
        public final String subtitle;
        public final String copyValue;   // for CALC
        public final String phoneNumber; // for CONTACT
        public final Uri contentUri;     // for FILE
        public final String mimeType;    // for FILE
        public final String actionId;    // for QUICK_ACTION

        public Result(
                Kind kind,
                String title,
                String subtitle,
                String copyValue,
                String phoneNumber,
                Uri contentUri,
                String mimeType,
                String actionId
        ) {
            this.kind = kind;
            this.title = title;
            this.subtitle = subtitle;
            this.copyValue = copyValue;
            this.phoneNumber = phoneNumber;
            this.contentUri = contentUri;
            this.mimeType = mimeType;
            this.actionId = actionId;
        }

        private static Result calc(String title, String subtitle, String copyValue) {
            return new Result(Kind.CALC, title, subtitle, copyValue, null, null, null, null);
        }

        private static Result contact(String title, String subtitle, String phoneNumber) {
            return new Result(Kind.CONTACT, title, subtitle, null, phoneNumber, null, null, null);
        }

        private static Result file(String title, String subtitle, Uri contentUri, String mimeType) {
            return new Result(Kind.FILE, title, subtitle, null, null, contentUri, mimeType, null);
        }

        private static Result quickAction(String title, String subtitle, String actionId) {
            return new Result(Kind.QUICK_ACTION, title, subtitle, null, null, null, null, actionId);
        }
    }

    private static final int MAX_EXPR_LENGTH = 256;
    private static final int MAX_PARSE_DEPTH = 64;

    private static final DateTimeFormatter UTC_FORMATTER =
            DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss 'UTC'", Locale.US)
                    .withZone(ZoneOffset.UTC);

    private static final Pattern HEX_LITERAL = Pattern.compile("^0[xX]([0-9a-fA-F_]+)$");
    private static final Pattern BIN_LITERAL = Pattern.compile("^0[bB]([01_]+)$");
    private static final Pattern BASE_CONV_PATTERN = Pattern.compile(
            "^([+-]?(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\\d+))\\s+(?:in|to)\\s+(hex|bin|binary|dec|decimal)$",
            Pattern.CASE_INSENSITIVE
    );
    private static final Pattern UNIT_CONV_PATTERN = Pattern.compile(
            "^([+-]?\\d+(?:\\.\\d+)?)\\s*([a-zA-Z°]+)(?:\\s+(?:to|in)\\s+|\\s*(?:->|=>)\\s*)([a-zA-Z°]+)$",
            Pattern.CASE_INSENSITIVE
    );

    private static final AtomicBoolean TORCH_CALLBACK_REGISTERED = new AtomicBoolean(false);
    private static volatile boolean sTorchOn = false;
    private static volatile String sTorchCameraId = null;

    private static final class QuickActionSpec {
        final String actionId;
        final String title;
        final String subtitle;
        final String[] keywords;

        QuickActionSpec(String actionId, String title, String subtitle, String... keywords) {
            this.actionId = actionId;
            this.title = title;
            this.subtitle = subtitle;
            this.keywords = keywords;
        }
    }

    private static final QuickActionSpec[] QUICK_ACTIONS = new QuickActionSpec[] {
            new QuickActionSpec(
                    "toggle_torch",
                    "Flashlight",
                    "Toggle camera torch",
                    "torch", "flashlight", "light", "lamp"
            ),
            new QuickActionSpec(
                    "settings_wifi",
                    "Wi-Fi Settings",
                    "Open wireless network settings",
                    "wifi", "wi-fi", "wireless", "network", "internet"
            ),
            new QuickActionSpec(
                    "settings_bt",
                    "Bluetooth Settings",
                    "Manage paired Bluetooth devices",
                    "bluetooth", "bt", "headphones", "audio"
            ),
            new QuickActionSpec(
                    "settings_display",
                    "Display Settings",
                    "Brightness, theme & refresh rate",
                    "display", "brightness", "screen", "dark mode"
            ),
            new QuickActionSpec(
                    "settings_sound",
                    "Sound & Vibration",
                    "Volume, ringtone & haptics",
                    "sound", "volume", "audio", "ringtone", "vibration"
            ),
            new QuickActionSpec(
                    "settings_battery",
                    "Battery",
                    "Power usage & battery saver",
                    "battery", "power", "charging"
            ),
            new QuickActionSpec(
                    "settings_main",
                    "System Settings",
                    "Open Android Settings",
                    "settings", "preferences", "system"
            ),
            new QuickActionSpec(
                    "settings_notif_access",
                    "Notification Access",
                    "Enable launcher badges & media controls",
                    "notifications", "badges", "notification access", "listener"
            ),
            new QuickActionSpec(
                    "action_timer",
                    "Set Timer",
                    "Start a countdown timer",
                    "timer", "countdown", "stopwatch"
            ),
            new QuickActionSpec(
                    "action_alarm",
                    "Set Alarm",
                    "Create or manage alarms",
                    "alarm", "wake", "clock"
            )
    };

    private SpotlightEngine() {}

    public static boolean isTorchOn() {
        return sTorchOn;
    }

    /**
     * Fuzzy ranking score:
     * 0       = no match
     * 1000    = exact match
     * 850     = prefix match
     * 700     = word-initial / camelCase acronym match
     * 500     = substring match
     * 200-400 = ordered subsequence match
     */
    public static int fuzzyScore(String query, String target) {
        if (query == null || target == null) return 0;
        String qTrim = query.trim();
        String tTrim = target.trim();
        if (qTrim.isEmpty() || tTrim.isEmpty()) return 0;

        String q = qTrim.toLowerCase(Locale.US);
        String t = tTrim.toLowerCase(Locale.US);

        if (t.equals(q)) {
            return 1000;
        }
        if (t.startsWith(q)) {
            return 850;
        }

        // Word-initial acronym match across whitespace, separators, and camelCase boundaries
        if (q.length() >= 2 && matchesWordInitialAcronym(q, tTrim)) {
            return 700;
        }

        if (t.contains(q)) {
            return 500;
        }

        return subsequenceScore(q, t);
    }

    private static boolean matchesWordInitialAcronym(String qLower, String targetOriginal) {
        StringBuilder initials = new StringBuilder();
        boolean prevBoundary = true;
        char prevChar = 0;
        for (int i = 0; i < targetOriginal.length(); i++) {
            char c = targetOriginal.charAt(i);
            boolean isSep = Character.isWhitespace(c)
                    || c == '-' || c == '_' || c == '.' || c == '/' || c == ':';
            if (isSep) {
                prevBoundary = true;
                prevChar = c;
                continue;
            }
            boolean isCamelBoundary = i > 0
                    && Character.isUpperCase(c)
                    && Character.isLowerCase(prevChar);
            if (prevBoundary || isCamelBoundary) {
                initials.append(Character.toLowerCase(c));
                prevBoundary = false;
            }
            prevChar = c;
        }
        String acro = initials.toString();
        if (acro.length() < qLower.length()) return false;
        if (acro.startsWith(qLower)) return true;
        // Allow ordered acronym subsequence starting at first word initial
        if (acro.charAt(0) != qLower.charAt(0)) return false;
        int qi = 1;
        for (int ai = 1; ai < acro.length() && qi < qLower.length(); ai++) {
            if (acro.charAt(ai) == qLower.charAt(qi)) {
                qi++;
            }
        }
        return qi == qLower.length();
    }

    private static int subsequenceScore(String qLower, String tLower) {
        int qLen = qLower.length();
        int tLen = tLower.length();
        if (qLen > tLen) return 0;

        int qi = 0;
        int firstIdx = -1;
        int lastIdx = -1;
        int prevMatchIdx = -2;
        int consecutive = 0;

        for (int ti = 0; ti < tLen && qi < qLen; ti++) {
            if (tLower.charAt(ti) == qLower.charAt(qi)) {
                if (firstIdx < 0) firstIdx = ti;
                if (ti == prevMatchIdx + 1) consecutive++;
                prevMatchIdx = ti;
                lastIdx = ti;
                qi++;
            }
        }
        if (qi < qLen) return 0;

        int span = Math.max(1, lastIdx - firstIdx + 1);
        int score = 200;
        if (firstIdx == 0) {
            score += 80;
        }
        if (qLen > 1) {
            score += (consecutive * 60) / (qLen - 1);
        } else {
            score += 30;
        }
        score += (qLen * 60) / span;
        return Math.max(200, Math.min(400, score));
    }

    /**
     * Evaluates math expressions, base conversions, unit conversions, and UTC/epoch queries.
     * Returns null when the query is not a recognized expression or yields NaN/Infinity.
     */
    public static Result evaluateExpression(String query) {
        if (query == null) return null;
        String q = query.trim();
        if (q.isEmpty() || q.length() > MAX_EXPR_LENGTH) return null;

        Result timeResult = tryEvaluateTimeKeyword(q);
        if (timeResult != null) return timeResult;

        Result baseResult = tryEvaluateBaseConversion(q);
        if (baseResult != null) return baseResult;

        Result unitResult = tryEvaluateUnitConversion(q);
        if (unitResult != null) return unitResult;

        return tryEvaluateMath(q);
    }

    private static Result tryEvaluateTimeKeyword(String q) {
        String lower = q.toLowerCase(Locale.US);
        if (!"utc".equals(lower)
                && !"epoch".equals(lower)
                && !"unix".equals(lower)
                && !"unixtime".equals(lower)) {
            return null;
        }
        long epochSec = System.currentTimeMillis() / 1000L;
        String utc = UTC_FORMATTER.format(Instant.ofEpochSecond(epochSec));
        if ("utc".equals(lower)) {
            return Result.calc(utc, "Epoch " + epochSec + " · Tap to copy", utc);
        }
        String epochStr = String.valueOf(epochSec);
        return Result.calc(epochStr, utc + " · Tap to copy", epochStr);
    }

    private static Result tryEvaluateBaseConversion(String q) {
        Matcher hexM = HEX_LITERAL.matcher(q);
        if (hexM.matches()) {
            try {
                String clean = hexM.group(1).replace("_", "");
                if (clean.isEmpty() || clean.length() > 32) return null;
                BigInteger val = new BigInteger(clean, 16);
                String dec = val.toString(10);
                String bin = "0b" + val.toString(2);
                String hex = "0x" + val.toString(16).toUpperCase(Locale.US);
                return Result.calc(dec, hex + " · " + bin + " · Tap to copy", dec);
            } catch (Throwable ignored) {
                return null;
            }
        }

        Matcher binM = BIN_LITERAL.matcher(q);
        if (binM.matches()) {
            try {
                String clean = binM.group(1).replace("_", "");
                if (clean.isEmpty() || clean.length() > 128) return null;
                BigInteger val = new BigInteger(clean, 2);
                String dec = val.toString(10);
                String hex = "0x" + val.toString(16).toUpperCase(Locale.US);
                return Result.calc(dec, hex + " · 0b" + val.toString(2) + " · Tap to copy", dec);
            } catch (Throwable ignored) {
                return null;
            }
        }

        Matcher convM = BASE_CONV_PATTERN.matcher(q);
        if (convM.matches()) {
            try {
                String rawNum = convM.group(1).replace("_", "");
                String targetBase = convM.group(2).toLowerCase(Locale.US);
                BigInteger val = parseIntegerLiteral(rawNum);
                if (val == null) return null;
                String sign = val.signum() < 0 ? "-" : "";
                BigInteger abs = val.abs();
                String dec = val.toString(10);
                String hex = sign + "0x" + abs.toString(16).toUpperCase(Locale.US);
                String bin = sign + "0b" + abs.toString(2);

                if ("hex".equals(targetBase)) {
                    return Result.calc(hex, "dec " + dec + " · " + bin + " · Tap to copy", hex);
                } else if ("bin".equals(targetBase) || "binary".equals(targetBase)) {
                    return Result.calc(bin, "dec " + dec + " · " + hex + " · Tap to copy", bin);
                } else {
                    return Result.calc(dec, hex + " · " + bin + " · Tap to copy", dec);
                }
            } catch (Throwable ignored) {
                return null;
            }
        }
        return null;
    }

    private static BigInteger parseIntegerLiteral(String raw) {
        if (raw == null || raw.isEmpty()) return null;
        boolean neg = false;
        String s = raw;
        if (s.startsWith("-")) {
            neg = true;
            s = s.substring(1);
        } else if (s.startsWith("+")) {
            s = s.substring(1);
        }
        BigInteger val;
        if (s.startsWith("0x") || s.startsWith("0X")) {
            String digits = s.substring(2);
            if (digits.isEmpty() || digits.length() > 32) return null;
            val = new BigInteger(digits, 16);
        } else if (s.startsWith("0b") || s.startsWith("0B")) {
            String digits = s.substring(2);
            if (digits.isEmpty() || digits.length() > 128) return null;
            val = new BigInteger(digits, 2);
        } else {
            if (s.isEmpty() || s.length() > 38) return null;
            val = new BigInteger(s, 10);
        }
        return neg ? val.negate() : val;
    }

    private static Result tryEvaluateUnitConversion(String q) {
        Matcher m = UNIT_CONV_PATTERN.matcher(q);
        if (!m.matches()) return null;
        double value;
        try {
            value = Double.parseDouble(m.group(1));
        } catch (Throwable ignored) {
            return null;
        }
        if (Double.isNaN(value) || Double.isInfinite(value)) return null;

        String fromUnit = normalizeUnit(m.group(2));
        String toUnit = normalizeUnit(m.group(3));
        if (fromUnit == null || toUnit == null || fromUnit.equals(toUnit)) return null;

        Double converted = convertUnit(value, fromUnit, toUnit);
        if (converted == null || Double.isNaN(converted) || Double.isInfinite(converted)) {
            return null;
        }

        String formattedVal = formatNumber(converted);
        String toLabel = displayUnit(toUnit);
        String fromLabel = displayUnit(fromUnit);
        String title = formattedVal + " " + toLabel;
        String subtitle = formatNumber(value) + " " + fromLabel + " → " + toLabel + " · Tap to copy";
        return Result.calc(title, subtitle, formattedVal);
    }

    private static String normalizeUnit(String raw) {
        if (raw == null) return null;
        String u = raw.trim().toLowerCase(Locale.US);
        if (u.startsWith("°")) {
            u = u.substring(1);
        }
        switch (u) {
            case "km": case "kilometer": case "kilometers": case "kilometre": case "kilometres":
                return "km";
            case "mi": case "mile": case "miles":
                return "mi";
            case "m": case "meter": case "meters": case "metre": case "metres":
                return "m";
            case "ft": case "foot": case "feet":
                return "ft";
            case "cm": case "centimeter": case "centimeters":
                return "cm";
            case "mm": case "millimeter": case "millimeters":
                return "mm";
            case "in": case "inch": case "inches":
                return "in";
            case "yd": case "yard": case "yards":
                return "yd";
            case "kg": case "kilogram": case "kilograms": case "kilo": case "kilos":
                return "kg";
            case "lb": case "lbs": case "pound": case "pounds":
                return "lb";
            case "g": case "gram": case "grams":
                return "g";
            case "mg":
                return "mg";
            case "oz": case "ounce": case "ounces":
                return "oz";
            case "c": case "celsius":
                return "c";
            case "f": case "fahrenheit":
                return "f";
            case "k": case "kelvin":
                return "k";
            case "b": case "byte": case "bytes":
                return "b";
            case "kb":
                return "kb";
            case "mb":
                return "mb";
            case "gb":
                return "gb";
            case "tb":
                return "tb";
            case "pb":
                return "pb";
            case "kib":
                return "kib";
            case "mib":
                return "mib";
            case "gib":
                return "gib";
            case "tib":
                return "tib";
            default:
                return null;
        }
    }

    private static String displayUnit(String norm) {
        switch (norm) {
            case "c": return "°C";
            case "f": return "°F";
            case "k": return "K";
            case "b": return "B";
            case "kb": return "KB";
            case "mb": return "MB";
            case "gb": return "GB";
            case "tb": return "TB";
            case "pb": return "PB";
            case "kib": return "KiB";
            case "mib": return "MiB";
            case "gib": return "GiB";
            case "tib": return "TiB";
            default: return norm;
        }
    }

    private static Double convertUnit(double value, String from, String to) {
        // Temperature
        if (isTempUnit(from) && isTempUnit(to)) {
            double c;
            if ("c".equals(from)) c = value;
            else if ("f".equals(from)) c = (value - 32.0) * 5.0 / 9.0;
            else c = value - 273.15;

            if ("c".equals(to)) return c;
            if ("f".equals(to)) return c * 9.0 / 5.0 + 32.0;
            return c + 273.15;
        }

        // Length (base: meters)
        Double fromLen = lengthFactorMeters(from);
        Double toLen = lengthFactorMeters(to);
        if (fromLen != null && toLen != null) {
            return (value * fromLen) / toLen;
        }

        // Mass (base: grams)
        Double fromMass = massFactorGrams(from);
        Double toMass = massFactorGrams(to);
        if (fromMass != null && toMass != null) {
            return (value * fromMass) / toMass;
        }

        // Digital storage (base: bytes; SI decimal for KB/MB/GB/TB, IEC binary for KiB/MiB/GiB/TiB)
        Double fromBytes = storageFactorBytes(from);
        Double toBytes = storageFactorBytes(to);
        if (fromBytes != null && toBytes != null) {
            return (value * fromBytes) / toBytes;
        }

        return null;
    }

    private static boolean isTempUnit(String u) {
        return "c".equals(u) || "f".equals(u) || "k".equals(u);
    }

    private static Double lengthFactorMeters(String u) {
        switch (u) {
            case "mm": return 0.001;
            case "cm": return 0.01;
            case "m":  return 1.0;
            case "km": return 1000.0;
            case "in": return 0.0254;
            case "ft": return 0.3048;
            case "yd": return 0.9144;
            case "mi": return 1609.344;
            default:   return null;
        }
    }

    private static Double massFactorGrams(String u) {
        switch (u) {
            case "mg": return 0.001;
            case "g":  return 1.0;
            case "kg": return 1000.0;
            case "oz": return 28.349523125;
            case "lb": return 453.59237;
            default:   return null;
        }
    }

    private static Double storageFactorBytes(String u) {
        switch (u) {
            case "b":   return 1.0;
            case "kb":  return 1e3;
            case "mb":  return 1e6;
            case "gb":  return 1e9;
            case "tb":  return 1e12;
            case "pb":  return 1e15;
            case "kib": return 1024.0;
            case "mib": return 1024.0 * 1024.0;
            case "gib": return 1024.0 * 1024.0 * 1024.0;
            case "tib": return 1024.0 * 1024.0 * 1024.0 * 1024.0;
            default:    return null;
        }
    }

    private static Result tryEvaluateMath(String q) {
        MathParser parser = new MathParser(q);
        try {
            double val = parser.parseAll();
            if (!parser.hadComputation) {
                return null;
            }
            if (Double.isNaN(val) || Double.isInfinite(val)) {
                return null;
            }
            String formatted = formatNumber(val);
            return Result.calc(formatted, q + " = · Tap to copy", formatted);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static final class MathParser {
        private final String src;
        private int pos = 0;
        private int depth = 0;
        boolean hadComputation = false;

        MathParser(String src) {
            this.src = src;
        }

        double parseAll() {
            double v = parseExpr();
            skipWs();
            if (pos != src.length()) {
                throw new IllegalArgumentException("Unexpected trailing input");
            }
            return v;
        }

        private void skipWs() {
            while (pos < src.length() && Character.isWhitespace(src.charAt(pos))) {
                pos++;
            }
        }

        private char peek() {
            skipWs();
            return pos < src.length() ? src.charAt(pos) : '\0';
        }

        private double parseExpr() {
            enter();
            try {
                double left = parseTerm();
                while (true) {
                    char c = peek();
                    if (c == '+') {
                        pos++;
                        hadComputation = true;
                        left += parseTerm();
                    } else if (c == '-') {
                        pos++;
                        hadComputation = true;
                        left -= parseTerm();
                    } else {
                        return left;
                    }
                }
            } finally {
                depth--;
            }
        }

        private double parseTerm() {
            enter();
            try {
                double left = parseUnary();
                while (true) {
                    char c = peek();
                    if (c == '*' || c == '×') {
                        pos++;
                        hadComputation = true;
                        left *= parseUnary();
                    } else if (c == '/' || c == '÷') {
                        pos++;
                        hadComputation = true;
                        double r = parseUnary();
                        if (r == 0.0) return Double.NaN;
                        left /= r;
                    } else if (c == '%') {
                        pos++;
                        hadComputation = true;
                        double r = parseUnary();
                        if (r == 0.0) return Double.NaN;
                        left %= r;
                    } else {
                        return left;
                    }
                }
            } finally {
                depth--;
            }
        }

        private double parseUnary() {
            enter();
            try {
                char c = peek();
                if (c == '-') {
                    pos++;
                    hadComputation = true;
                    return -parseUnary();
                }
                if (c == '+') {
                    pos++;
                    hadComputation = true;
                    return parseUnary();
                }
                return parsePower();
            } finally {
                depth--;
            }
        }

        private double parsePower() {
            enter();
            try {
                double base = parsePrimary();
                if (peek() == '^') {
                    pos++;
                    hadComputation = true;
                    double exp = parseUnary();
                    return Math.pow(base, exp);
                }
                return base;
            } finally {
                depth--;
            }
        }

        private double parsePrimary() {
            enter();
            try {
                char c = peek();
                if (c == '(') {
                    pos++;
                    double v = parseExpr();
                    if (peek() != ')') {
                        throw new IllegalArgumentException("Missing closing parenthesis");
                    }
                    pos++;
                    return v;
                }
                if ((c >= '0' && c <= '9') || c == '.') {
                    return parseNumber();
                }
                if (Character.isLetter(c)) {
                    return parseIdentOrFunction();
                }
                throw new IllegalArgumentException("Unexpected char: " + c);
            } finally {
                depth--;
            }
        }

        private double parseNumber() {
            skipWs();
            int start = pos;
            boolean sawDigit = false;
            boolean sawDot = false;
            while (pos < src.length()) {
                char c = src.charAt(pos);
                if (c >= '0' && c <= '9') {
                    sawDigit = true;
                    pos++;
                } else if (c == '.' && !sawDot) {
                    sawDot = true;
                    pos++;
                } else {
                    break;
                }
            }
            if (!sawDigit) {
                throw new IllegalArgumentException("Invalid number");
            }
            // Scientific notation inside numbers (e.g. 1e5, 2.5e-3)
            if (pos < src.length() && (src.charAt(pos) == 'e' || src.charAt(pos) == 'E')) {
                int expStart = pos;
                pos++;
                if (pos < src.length() && (src.charAt(pos) == '+' || src.charAt(pos) == '-')) {
                    pos++;
                }
                int digitsStart = pos;
                while (pos < src.length() && src.charAt(pos) >= '0' && src.charAt(pos) <= '9') {
                    pos++;
                }
                if (pos == digitsStart) {
                    pos = expStart;
                } else {
                    hadComputation = true;
                }
            }
            return Double.parseDouble(src.substring(start, pos));
        }

        private double parseIdentOrFunction() {
            skipWs();
            int start = pos;
            while (pos < src.length() && Character.isLetterOrDigit(src.charAt(pos))) {
                pos++;
            }
            String ident = src.substring(start, pos).toLowerCase(Locale.US);
            if (peek() == '(') {
                pos++;
                double arg = parseExpr();
                if (peek() != ')') {
                    throw new IllegalArgumentException("Missing ')' after function arg");
                }
                pos++;
                hadComputation = true;
                switch (ident) {
                    case "sqrt": return Math.sqrt(arg);
                    case "abs":  return Math.abs(arg);
                    case "sin":  return Math.sin(arg);
                    case "cos":  return Math.cos(arg);
                    case "tan":  return Math.tan(arg);
                    case "log":  return Math.log10(arg);
                    case "ln":   return Math.log(arg);
                    case "exp":  return Math.exp(arg);
                    default:     throw new IllegalArgumentException("Unknown function: " + ident);
                }
            }
            if ("pi".equals(ident)) {
                hadComputation = true;
                return Math.PI;
            }
            if ("e".equals(ident)) {
                return Math.E;
            }
            throw new IllegalArgumentException("Unknown identifier: " + ident);
        }

        private void enter() {
            if (++depth > MAX_PARSE_DEPTH) {
                throw new IllegalArgumentException("Expression too deeply nested");
            }
        }
    }

    private static String formatNumber(double val) {
        if (Math.abs(val) < 1e-12) {
            return "0";
        }
        double rounded = Math.rint(val);
        if (Math.abs(val - rounded) < 1e-9 && Math.abs(val) < 1e15) {
            return Long.toString(Math.round(rounded));
        }
        if (Math.abs(val) >= 1e12 || Math.abs(val) < 1e-6) {
            String sci = String.format(Locale.US, "%.6e", val);
            int eIdx = sci.indexOf('e');
            if (eIdx > 0) {
                String mantissa = trimTrailingZeros(sci.substring(0, eIdx));
                return mantissa + sci.substring(eIdx);
            }
            return sci;
        }
        return trimTrailingZeros(String.format(Locale.US, "%.6f", val));
    }

    private static String trimTrailingZeros(String formatted) {
        if (!formatted.contains(".")) return formatted;
        int end = formatted.length();
        while (end > 0 && formatted.charAt(end - 1) == '0') {
            end--;
        }
        if (end > 0 && formatted.charAt(end - 1) == '.') {
            end--;
        }
        String out = formatted.substring(0, end);
        return "-0".equals(out) ? "0" : out;
    }

    /**
     * Searches built-in quick system actions by title and keywords.
     */
    public static List<Result> searchQuickActions(String query) {
        if (query == null) return Collections.emptyList();
        String q = query.trim();
        if (q.isEmpty()) return Collections.emptyList();

        List<ScoredResult> scored = new ArrayList<>();
        for (QuickActionSpec spec : QUICK_ACTIONS) {
            int best = fuzzyScore(q, spec.title);
            for (String kw : spec.keywords) {
                int s = fuzzyScore(q, kw);
                if (s > best) best = s;
            }
            int threshold = q.length() == 1 ? 800 : 400;
            if (best >= threshold) {
                String title = spec.title;
                String subtitle = spec.subtitle;
                if ("toggle_torch".equals(spec.actionId)) {
                    boolean on = sTorchOn;
                    title = on ? "Flashlight · ON" : "Flashlight · OFF";
                    subtitle = on ? "Tap to turn off torch" : "Tap to turn on torch";
                }
                scored.add(new ScoredResult(best, Result.quickAction(title, subtitle, spec.actionId)));
            }
        }
        if (scored.isEmpty()) return Collections.emptyList();

        Collections.sort(scored, new Comparator<ScoredResult>() {
            @Override
            public int compare(ScoredResult a, ScoredResult b) {
                int c = Integer.compare(b.score, a.score);
                if (c != 0) return c;
                return a.result.title.compareToIgnoreCase(b.result.title);
            }
        });
        List<Result> out = new ArrayList<>(scored.size());
        for (ScoredResult sr : scored) {
            out.add(sr.result);
        }
        return out;
    }

    /**
     * Executes a quick action by actionId (real flashlight toggle or Android settings/clock intent).
     */
    public static boolean executeQuickAction(Context ctx, String actionId) {
        if (ctx == null || actionId == null || actionId.isEmpty()) return false;
        if ("toggle_torch".equals(actionId)) {
            return toggleTorch(ctx);
        }
        switch (actionId) {
            case "settings_wifi":
                return startNewTask(ctx, new Intent(Settings.ACTION_WIFI_SETTINGS));
            case "settings_bt":
                return startNewTask(ctx, new Intent(Settings.ACTION_BLUETOOTH_SETTINGS));
            case "settings_display":
                return startNewTask(ctx, new Intent(Settings.ACTION_DISPLAY_SETTINGS));
            case "settings_sound":
                return startNewTask(ctx, new Intent(Settings.ACTION_SOUND_SETTINGS));
            case "settings_battery":
                return startNewTask(ctx, new Intent(Intent.ACTION_POWER_USAGE_SUMMARY))
                        || startNewTask(ctx, new Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS))
                        || startNewTask(ctx, new Intent(Settings.ACTION_SETTINGS));
            case "settings_main":
                return startNewTask(ctx, new Intent(Settings.ACTION_SETTINGS));
            case "settings_notif_access":
                return startNewTask(ctx, new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS));
            case "action_timer": {
                Intent timer = new Intent(AlarmClock.ACTION_SET_TIMER)
                        .putExtra(AlarmClock.EXTRA_SKIP_UI, false);
                return startNewTask(ctx, timer)
                        || startNewTask(ctx, new Intent(AlarmClock.ACTION_SHOW_TIMERS));
            }
            case "action_alarm": {
                Intent alarm = new Intent(AlarmClock.ACTION_SET_ALARM)
                        .putExtra(AlarmClock.EXTRA_SKIP_UI, false);
                return startNewTask(ctx, alarm)
                        || startNewTask(ctx, new Intent(AlarmClock.ACTION_SHOW_ALARMS));
            }
            default:
                return false;
        }
    }

    private static boolean toggleTorch(Context ctx) {
        try {
            Context appCtx = ctx.getApplicationContext();
            CameraManager cm = appCtx.getSystemService(CameraManager.class);
            if (cm == null) return false;

            ensureTorchCallbackRegistered(cm);

            String cameraId = resolveTorchCameraId(cm);
            if (cameraId == null) return false;

            boolean nextState = !sTorchOn;
            cm.setTorchMode(cameraId, nextState);
            sTorchOn = nextState;
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static void ensureTorchCallbackRegistered(CameraManager cm) {
        if (!TORCH_CALLBACK_REGISTERED.compareAndSet(false, true)) return;
        try {
            cm.registerTorchCallback(new CameraManager.TorchCallback() {
                @Override
                public void onTorchModeChanged(String cameraId, boolean enabled) {
                    if (sTorchCameraId == null || sTorchCameraId.equals(cameraId)) {
                        sTorchOn = enabled;
                    }
                }

                @Override
                public void onTorchModeUnavailable(String cameraId) {
                    if (sTorchCameraId == null || sTorchCameraId.equals(cameraId)) {
                        sTorchOn = false;
                    }
                }
            }, new Handler(Looper.getMainLooper()));
        } catch (Throwable ignored) {
            TORCH_CALLBACK_REGISTERED.set(false);
        }
    }

    private static String resolveTorchCameraId(CameraManager cm) {
        if (sTorchCameraId != null) return sTorchCameraId;
        try {
            String fallback = null;
            for (String id : cm.getCameraIdList()) {
                CameraCharacteristics chars = cm.getCameraCharacteristics(id);
                Boolean hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE);
                if (!Boolean.TRUE.equals(hasFlash)) continue;
                Integer facing = chars.get(CameraCharacteristics.LENS_FACING);
                if (facing != null && facing == CameraCharacteristics.LENS_FACING_BACK) {
                    sTorchCameraId = id;
                    return id;
                }
                if (fallback == null) {
                    fallback = id;
                }
            }
            sTorchCameraId = fallback;
            return fallback;
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static boolean startNewTask(Context ctx, Intent intent) {
        try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(intent);
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    /**
     * Searches Android phone contacts when READ_CONTACTS is granted.
     * Deduplicates by normalized phone number and returns up to {@code limit} ranked matches.
     */
    public static List<Result> searchContacts(Context ctx, String query, int limit) {
        if (ctx == null || query == null || limit <= 0) return Collections.emptyList();
        String q = query.trim();
        if (q.length() < 2) return Collections.emptyList();

        try {
            if (ctx.checkSelfPermission(Manifest.permission.READ_CONTACTS)
                    != PackageManager.PERMISSION_GRANTED) {
                return Collections.emptyList();
            }

            String[] projection = new String[] {
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER,
                    ContactsContract.CommonDataKinds.Phone.TYPE,
                    ContactsContract.CommonDataKinds.Phone.LABEL
            };
            String like = "%" + q + "%";
            String selection = ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " LIKE ? OR "
                    + ContactsContract.CommonDataKinds.Phone.NUMBER + " LIKE ?";
            String[] args = new String[] { like, like };
            String sortOrder = ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE NOCASE ASC";

            Set<String> seenNormalized = new HashSet<>();
            List<ScoredResult> matches = new ArrayList<>();

            try (Cursor c = ctx.getContentResolver().query(
                    ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                    projection, selection, args, sortOrder)) {
                if (c == null) return Collections.emptyList();
                int scanned = 0;
                while (c.moveToNext() && scanned < 120) {
                    scanned++;
                    String name = c.getString(0);
                    String rawNum = c.getString(1);
                    if (rawNum == null) continue;
                    String number = rawNum.trim();
                    if (number.isEmpty()) continue;

                    String normalized = PhoneNumberUtils.normalizeNumber(number);
                    if (normalized == null || normalized.isEmpty()) {
                        normalized = number.replaceAll("[^0-9+]", "");
                    }
                    if (normalized.isEmpty() || !seenNormalized.add(normalized)) {
                        continue;
                    }

                    String displayName = (name != null && !name.trim().isEmpty()) ? name.trim() : number;
                    int type = c.getInt(2);
                    String customLabel = c.getString(3);
                    CharSequence typeLabel = ContactsContract.CommonDataKinds.Phone.getTypeLabel(
                            ctx.getResources(), type, customLabel);
                    String subtitle = (typeLabel != null && typeLabel.length() > 0)
                            ? (typeLabel + " · " + number)
                            : number;

                    int score = Math.max(fuzzyScore(q, displayName), fuzzyScore(q, number));
                    matches.add(new ScoredResult(score, Result.contact(displayName, subtitle, number)));
                }
            }

            if (matches.isEmpty()) return Collections.emptyList();
            Collections.sort(matches, new Comparator<ScoredResult>() {
                @Override
                public int compare(ScoredResult a, ScoredResult b) {
                    int c = Integer.compare(b.score, a.score);
                    if (c != 0) return c;
                    return a.result.title.compareToIgnoreCase(b.result.title);
                }
            });

            int count = Math.min(limit, matches.size());
            List<Result> out = new ArrayList<>(count);
            for (int i = 0; i < count; i++) {
                out.add(matches.get(i).result);
            }
            return out;
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    /**
     * Searches recent images and screenshots in MediaStore when image storage permission is granted.
     */
    public static List<Result> searchRecentFiles(Context ctx, String query, int limit) {
        if (ctx == null || query == null || limit <= 0) return Collections.emptyList();
        String q = query.trim();
        if (q.length() < 2) return Collections.emptyList();

        try {
            String perm = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                    ? Manifest.permission.READ_MEDIA_IMAGES
                    : Manifest.permission.READ_EXTERNAL_STORAGE;
            if (ctx.checkSelfPermission(perm) != PackageManager.PERMISSION_GRANTED) {
                return Collections.emptyList();
            }

            String qLower = q.toLowerCase(Locale.US);
            boolean allRecentKeyword = "recent".equals(qLower)
                    || "recents".equals(qLower)
                    || "photo".equals(qLower)
                    || "photos".equals(qLower)
                    || "image".equals(qLower)
                    || "images".equals(qLower)
                    || (qLower.length() >= 3 && ("recent".startsWith(qLower) || "photos".startsWith(qLower)));
            boolean screenshotKeyword = "screenshot".equals(qLower)
                    || "screenshots".equals(qLower)
                    || (qLower.length() >= 3 && "screenshots".startsWith(qLower));

            String[] projection = new String[] {
                    MediaStore.Images.Media._ID,
                    MediaStore.Images.Media.DISPLAY_NAME,
                    MediaStore.Images.Media.MIME_TYPE,
                    MediaStore.Images.Media.SIZE,
                    MediaStore.Images.Media.DATE_MODIFIED,
                    MediaStore.Images.Media.RELATIVE_PATH
            };

            Bundle queryArgs = new Bundle();
            queryArgs.putString(
                    ContentResolver.QUERY_ARG_SQL_SORT_ORDER,
                    MediaStore.Images.Media.DATE_MODIFIED + " DESC"
            );
            queryArgs.putInt(ContentResolver.QUERY_ARG_LIMIT, limit);

            if (screenshotKeyword) {
                queryArgs.putString(
                        ContentResolver.QUERY_ARG_SQL_SELECTION,
                        "LOWER(" + MediaStore.Images.Media.DISPLAY_NAME + ") LIKE ? OR LOWER("
                                + MediaStore.Images.Media.RELATIVE_PATH + ") LIKE ?"
                );
                queryArgs.putStringArray(
                        ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS,
                        new String[] { "%screenshot%", "%screenshot%" }
                );
            } else if (!allRecentKeyword) {
                String like = "%" + qLower + "%";
                queryArgs.putString(
                        ContentResolver.QUERY_ARG_SQL_SELECTION,
                        "LOWER(" + MediaStore.Images.Media.DISPLAY_NAME + ") LIKE ? OR LOWER("
                                + MediaStore.Images.Media.RELATIVE_PATH + ") LIKE ?"
                );
                queryArgs.putStringArray(
                        ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS,
                        new String[] { like, like }
                );
            }

            List<Result> out = new ArrayList<>();
            long nowSec = System.currentTimeMillis() / 1000L;

            try (Cursor c = ctx.getContentResolver().query(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    projection, queryArgs, null)) {
                if (c == null) return Collections.emptyList();
                while (c.moveToNext() && out.size() < limit) {
                    long id = c.getLong(0);
                    String displayName = c.getString(1);
                    String mime = c.getString(2);
                    long sizeBytes = c.getLong(3);
                    long dateModSec = c.getLong(4);

                    if (displayName == null || displayName.trim().isEmpty()) {
                        displayName = "Image #" + id;
                    }
                    if (mime == null || mime.trim().isEmpty()) {
                        mime = "image/*";
                    }
                    Uri contentUri = ContentUris.withAppendedId(
                            MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id);
                    String subtitle = formatHumanSize(sizeBytes) + " · " + formatRelativeAge(nowSec - dateModSec);
                    out.add(Result.file(displayName.trim(), subtitle, contentUri, mime));
                }
            }
            return out;
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    private static String formatHumanSize(long bytes) {
        if (bytes < 1024L) return Math.max(0L, bytes) + " B";
        if (bytes < 1024L * 1024L) {
            return String.format(Locale.US, "%.0f KB", bytes / 1024.0);
        }
        return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
    }

    private static String formatRelativeAge(long deltaSec) {
        if (deltaSec < 60L) return "just now";
        long mins = deltaSec / 60L;
        if (mins < 60L) return mins + "m ago";
        long hours = mins / 60L;
        if (hours < 24L) return hours + "h ago";
        long days = hours / 24L;
        if (days < 30L) return days + "d ago";
        long months = days / 30L;
        if (months < 12L) return months + "mo ago";
        return (days / 365L) + "y ago";
    }

    private static final class ScoredResult {
        final int score;
        final Result result;

        ScoredResult(int score, Result result) {
            this.score = score;
            this.result = result;
        }
    }
}
