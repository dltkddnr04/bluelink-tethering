package com.nemesis.bluelinktethering;

import android.app.Activity;
import android.app.AlertDialog;
import android.annotation.TargetApi;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.NetworkInfo;
import android.net.NetworkCapabilities;
import android.net.Network;
import android.net.LinkProperties;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.ArrayAdapter;
import android.widget.LinearLayout;
import android.widget.Spinner;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.IOException;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.Date;
import java.util.Enumeration;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.UUID;
import java.util.Timer;
import java.util.TimerTask;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.net.Inet4Address;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.SocketException;
import java.util.regex.Pattern;

/** Public-API snapshot and bounded, fixed-command NEMESIS diagnostics. */
public final class MainActivity extends Activity {
    private static final int REQUEST_EXPORT = 19;
    private static final long COLLECTOR_TIMEOUT_MS = 120000L;
    private static final int MAX_OUTPUT_CHARS = 524288;
    private static final int MAX_LINE_CHARS = 2048;
    private static final int MAX_CHECKS = 1400;
    private static final int MAX_HISTORY = 16;
    private static final int MAX_NETWORKS = 128;
    private static final long MAX_HISTORY_BYTES = 12L * 1024L * 1024L;
    private static final String HISTORY_FILE = "diagnostic-captures-v2.json";
    private static final String NEMESIS_BINARY = "/system/xbin/nemesis";
    private static final String COLLECTOR_COMMAND = "/system/bin/sh /data/nemesis/apps/5w.bluelink.tethering/bin/diagnose.sh";
    private static final Pattern TOKEN = Pattern.compile("[a-z][a-z0-9_]{0,47}");
    private static final Pattern MACHINE_SUMMARY = Pattern.compile("(?:[a-z][a-z0-9_]*=[a-z0-9._-]+)(?:,[a-z][a-z0-9_]*=[a-z0-9._-]+)*");
    private static final Pattern SENSITIVE_KEY = Pattern.compile("(?i)^(ssid|bssid|mac|mac_address|hwaddr|hw_address|address|addr|ip|ip_address|ip6|gateway|dns|password|passwd|credential|psk|secret|key|wpa|wifi_name|wifi_password)$");
    private static final Pattern IPV4_VALUE = Pattern.compile("(?:^|=)(?:\\d{1,3}\\.){3}\\d{1,3}(?:,|$)");
    private static final Pattern IPV6_VALUE = Pattern.compile("(?i)(?:^|=)(?:[0-9a-f]{0,4}:){2,}[0-9a-f:]{2,}(?:,|$)");
    private static final Pattern MAC_VALUE = Pattern.compile("(?i)(?:^|=)(?:[0-9a-f]{2}:){5}[0-9a-f]{2}(?:,|$)");

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final List<Check> checks = new ArrayList<Check>();
    private final List<Capture> captures = new ArrayList<Capture>();
    private TextView report;
    private TextView activityStatus;
    private Button refreshButton;
    private Button exportButton;
    private Button deleteButton;
    private Spinner phaseSelector;
    private Spinner historySelector;
    private boolean busy;
    private boolean exporting;
    private boolean historyAvailable = true;
    private String historyError;
    private String selectedPhase = "initial";
    private String activePhase = "initial";
    private long startedAt;
    private String generatedAt;
    private volatile Process activeProcess;
    private long lastProgressAt;

    private final Runnable elapsedUpdater = new Runnable() {
        @Override public void run() {
            if (!busy || activityStatus == null) return;
            long seconds = Math.max(0L, (System.currentTimeMillis() - startedAt) / 1000L);
            activityStatus.setText("Capturing " + activePhase + " · elapsed " + seconds + " s");
            handler.postDelayed(this, 1000L);
        }
    };

    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        loadHistory();
        buildScreen();
        updateIdleStatus();
        report.setText("Run diagnostics when you are ready.\n\nNo IP addresses, MAC addresses, Wi-Fi names, or credentials are collected or displayed.");
        refreshHistorySelector(0);
    }

    private void buildScreen() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(18), dp(14), dp(18), dp(14));
        root.setBackgroundColor(0xff101820);

        TextView title = new TextView(this);
        title.setText(R.string.screen_title);
        title.setTextColor(0xffe8f1f5);
        title.setTextSize(20);
        title.setGravity(Gravity.CENTER_VERTICAL);
        root.addView(title, new LinearLayout.LayoutParams(-1, dp(46)));

        TextView subtitle = new TextView(this);
        subtitle.setText(R.string.screen_subtitle);
        subtitle.setTextColor(0xff9cb0bb);
        subtitle.setTextSize(14);
        root.addView(subtitle, new LinearLayout.LayoutParams(-1, dp(42)));

        activityStatus = new TextView(this);
        activityStatus.setTextColor(0xff9cb0bb);
        activityStatus.setTextSize(13);
        activityStatus.setPadding(0, dp(4), 0, dp(8));
        root.addView(activityStatus, new LinearLayout.LayoutParams(-1, -2));

        TextView phaseLabel = new TextView(this);
        phaseLabel.setText("Vehicle state to capture");
        phaseLabel.setTextColor(0xff9cb0bb);
        root.addView(phaseLabel, new LinearLayout.LayoutParams(-1, -2));
        phaseSelector = new Spinner(this);
        String[] phases = new String[] {"initial", "carplay_connected", "comma_wifi_attempt", "simultaneous"};
        ArrayAdapter<String> phaseAdapter = new ArrayAdapter<String>(this, android.R.layout.simple_spinner_item, phases);
        phaseAdapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        phaseSelector.setAdapter(phaseAdapter);
        root.addView(phaseSelector, new LinearLayout.LayoutParams(-1, dp(48)));

        refreshButton = new Button(this);
        refreshButton.setText(R.string.capture_phase);
        root.addView(refreshButton, new LinearLayout.LayoutParams(-1, dp(54)));

        TextView historyLabel = new TextView(this);
        historyLabel.setText("Saved captures · newest first");
        historyLabel.setTextColor(0xff9cb0bb);
        root.addView(historyLabel, new LinearLayout.LayoutParams(-1, -2));
        historySelector = new Spinner(this);
        root.addView(historySelector, new LinearLayout.LayoutParams(-1, dp(48)));

        deleteButton = new Button(this);
        deleteButton.setText(R.string.delete_capture);
        root.addView(deleteButton, new LinearLayout.LayoutParams(-1, dp(48)));

        exportButton = new Button(this);
        exportButton.setText(R.string.export_json);
        root.addView(exportButton, new LinearLayout.LayoutParams(-1, dp(54)));

        report = new TextView(this);
        report.setTextColor(0xffd6e2e8);
        report.setTextSize(15);
        report.setLineSpacing(dp(3), 1.0f);
        report.setPadding(dp(4), dp(12), dp(4), dp(24));
        root.addView(report, new LinearLayout.LayoutParams(-1, -2));
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.addView(root);
        setContentView(scroll);

        refreshButton.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View view) { refreshSnapshot(); }
        });
        exportButton.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View view) { beginExport(); }
        });
        phaseSelector.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(android.widget.AdapterView<?> parent, View view, int position, long id) {
                selectedPhase = new String[] {"initial", "carplay_connected", "comma_wifi_attempt", "simultaneous"}[position];
            }
            @Override public void onNothingSelected(android.widget.AdapterView<?> parent) { }
        });
        historySelector.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(android.widget.AdapterView<?> parent, View view, int position, long id) {
                if (position == 0) {
                    if (!checks.isEmpty()) report.setText(renderChecks(checks));
                    deleteButton.setEnabled(false);
                } else {
                    int index = position - 1;
                    if (index >= 0 && index < captures.size()) {
                        Capture capture = captures.get(captures.size() - 1 - index);
                        report.setText("Capture " + capture.phase + " · " + capture.generatedAt + "\nID " + capture.captureId + "\n\n" + renderChecks(capture.checks));
                        deleteButton.setEnabled(true);
                    }
                }
            }
            @Override public void onNothingSelected(android.widget.AdapterView<?> parent) { }
        });
        deleteButton.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View view) { confirmDeleteSelectedCapture(); }
        });
    }

    private void refreshSnapshot() {
        if (busy || exporting || !historyAvailable) return;
        synchronized (captures) {
            if (captures.size() >= MAX_HISTORY) {
                activityStatus.setText("History is full (" + MAX_HISTORY + "). Delete a saved capture before collecting another.");
                return;
            }
        }
        busy = true;
        final String phase = selectedPhase;
        activePhase = phase;
        lastProgressAt = 0L;
        startedAt = System.currentTimeMillis();
        refreshButton.setEnabled(false);
        exportButton.setEnabled(false);
        deleteButton.setEnabled(false);
        activityStatus.setText("Starting capture: " + phase + "…");
        report.setText("Diagnostics are running.\n\nNo IP addresses, MAC addresses, Wi-Fi names, or credentials are collected or displayed.");
        handler.post(elapsedUpdater);
        worker.execute(new Runnable() {
            @Override public void run() {
                final List<Check> result = new ArrayList<Check>();
                result.addAll(collectFrameworkChecks());
                collectNemesisChecks(result);
                final String captureTime = isoTimestamp();
                final Capture capture = new Capture(UUID.randomUUID().toString(), phase, captureTime, result);
                final boolean saved = persistCapture(capture);
                generatedAt = captureTime;
                handler.post(new Runnable() {
                    @Override public void run() { showResults(result, capture, saved); }
                });
            }
        });
    }

    private List<Check> collectFrameworkChecks() {
        List<Check> result = new ArrayList<Check>();
        try {
            ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (manager == null) {
                result.add(new Check("active_network", "android_service", "failed", "Android connectivity service is unavailable."));
                result.add(new Check("network_transport", "android_service", "failed", "Transport details could not be read."));
                return result;
            }
            NetworkInfo active = manager.getActiveNetworkInfo();
            if (active == null) {
                result.add(new Check("active_network", "android_service", "ok", "Android reports no active network."));
                result.add(new Check("network_transport", "android_service", "ok", "No active network transport is reported."));
            } else {
                String transport = transportName(active.getType());
                String state = active.isConnected() ? "connected" : "not connected";
                result.add(new Check("active_network", "android_service", "ok", "Android reports an active " + transport + " network that is " + state + "."));
                if (Build.VERSION.SDK_INT >= 21) {
                    String capabilities = capabilityTransports(manager);
                    result.add(new Check("network_transport", "android_service", "ok", capabilities));
                } else {
                    result.add(new Check("network_transport", "android_service", "unsupported", "Detailed network transport capabilities require Android 5.0 or later."));
                }
            }
        } catch (SecurityException e) {
            result.add(new Check("active_network", "android_service", "permission_denied", "Android denied access to connectivity state."));
            result.add(new Check("network_transport", "android_service", "permission_denied", "Android denied access to transport details."));
        } catch (RuntimeException e) {
            result.add(new Check("active_network", "android_service", "failed", "Connectivity state could not be read."));
            result.add(new Check("network_transport", "android_service", "failed", "Transport details could not be read."));
        }
        result.add(new Check("ap_owner", "android_service", "unsupported", "Public Android APIs do not identify which service owns an access point."));
        result.add(new Check("connected_clients", "android_service", "unsupported", "Public Android APIs do not provide the access point client list or DHCP leases."));
        result.add(new Check("upstream_authorization", "android_service", "unsupported", "A network connection alone cannot establish whether upstream sharing is authorized."));
        result.add(collectInterfaceCounts());
        result.addAll(collectAndroidNetworks());
        return result;
    }

    private List<Check> collectAndroidNetworks() {
        List<Check> result = new ArrayList<Check>();
        if (Build.VERSION.SDK_INT < 21) {
            result.add(new Check("android_network_api", "android_network", "unsupported", "api_level=" + Build.VERSION.SDK_INT + ",available=0"));
            return result;
        }
        try {
            ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            Network[] networks = manager == null ? null : manager.getAllNetworks();
            if (networks == null) {
                result.add(new Check("android_network_api", "android_network", "failed", "api_level=" + Build.VERSION.SDK_INT + ",available=0"));
                return result;
            }
            int count = Math.min(networks.length, MAX_NETWORKS);
            for (int i = 0; i < count; i++) {
                Network network = networks[i];
                NetworkCapabilities caps = manager.getNetworkCapabilities(network);
                LinkProperties links = manager.getLinkProperties(network);
                int ifindex = 0;
                if (links != null && links.getInterfaceName() != null) {
                    try {
                        NetworkInterface iface = NetworkInterface.getByName(links.getInterfaceName());
                        if (iface != null) ifindex = iface.getIndex();
                    } catch (SocketException ignored) { }
                }
                result.add(new Check("android_network_" + i, "android_network", "ok", networkSummary(i, ifindex, caps)));
            }
            if (networks.length > MAX_NETWORKS) {
                result.add(new Check("android_network_truncated", "android_network", "failed", "reported=" + networks.length + ",included=" + MAX_NETWORKS));
            }
        } catch (SecurityException e) {
            result.add(new Check("android_network_api", "android_network", "permission_denied", "api_level=" + Build.VERSION.SDK_INT + ",available=0"));
        } catch (RuntimeException e) {
            result.add(new Check("android_network_api", "android_network", "failed", "api_level=" + Build.VERSION.SDK_INT + ",available=0"));
        }
        return result;
    }

    @TargetApi(21)
    private static String networkSummary(int networkId, int ifindex, NetworkCapabilities c) {
        StringBuilder s = new StringBuilder();
        s.append("network_id=").append(networkId).append(",ifindex=").append(Math.max(0, ifindex));
        s.append(",transport_wifi=").append(flag(c, NetworkCapabilities.TRANSPORT_WIFI));
        s.append(",transport_cellular=").append(flag(c, NetworkCapabilities.TRANSPORT_CELLULAR));
        s.append(",transport_ethernet=").append(flag(c, NetworkCapabilities.TRANSPORT_ETHERNET));
        s.append(",transport_bluetooth=").append(flag(c, NetworkCapabilities.TRANSPORT_BLUETOOTH));
        s.append(",transport_vpn=").append(flag(c, NetworkCapabilities.TRANSPORT_VPN));
        s.append(",cap_internet=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_INTERNET));
        s.append(",cap_not_metered=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_NOT_METERED));
        s.append(",cap_not_restricted=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED));
        s.append(",cap_trusted=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_TRUSTED));
        s.append(",cap_not_vpn=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_NOT_VPN));
        if (Build.VERSION.SDK_INT >= 23) {
            s.append(",cap_validated=").append(capabilityFlag(c, NetworkCapabilities.NET_CAPABILITY_VALIDATED));
        }
        return s.toString();
    }

    @TargetApi(21)
    private static int flag(NetworkCapabilities c, int transport) {
        return c != null && c.hasTransport(transport) ? 1 : 0;
    }

    @TargetApi(21)
    private static int capabilityFlag(NetworkCapabilities c, int capability) {
        return c != null && c.hasCapability(capability) ? 1 : 0;
    }

    private Check collectInterfaceCounts() {
        int total = 0;
        int up = 0;
        int ipv4 = 0;
        int ipv6 = 0;
        try {
            Enumeration<NetworkInterface> interfaces = NetworkInterface.getNetworkInterfaces();
            if (interfaces == null) return new Check("visible_interfaces", "android_framework", "ok", "total=0,up=0,ipv4=0,ipv6=0");
            while (interfaces.hasMoreElements() && total < 128) {
                NetworkInterface network = interfaces.nextElement();
                total++;
                if (network.isUp()) up++;
                Enumeration<InetAddress> addresses = network.getInetAddresses();
                while (addresses.hasMoreElements() && ipv4 + ipv6 < 512) {
                    InetAddress address = addresses.nextElement();
                    if (address instanceof Inet4Address) ipv4++;
                    else if (address instanceof Inet6Address) ipv6++;
                }
            }
            return new Check("visible_interfaces", "android_framework", "ok", "total=" + total + ",up=" + up + ",ipv4=" + ipv4 + ",ipv6=" + ipv6);
        } catch (SocketException e) {
            return new Check("visible_interfaces", "android_framework", "failed", "total=" + total + ",up=" + up + ",ipv4=" + ipv4 + ",ipv6=" + ipv6);
        } catch (SecurityException e) {
            return new Check("visible_interfaces", "android_framework", "permission_denied", "total=" + total + ",up=" + up + ",ipv4=" + ipv4 + ",ipv6=" + ipv6);
        } catch (RuntimeException e) {
            return new Check("visible_interfaces", "android_framework", "failed", "total=" + total + ",up=" + up + ",ipv4=" + ipv4 + ",ipv6=" + ipv6);
        }
    }

    @TargetApi(21)
    private String capabilityTransports(ConnectivityManager manager) {
        Network active = null;
        try {
            if (Build.VERSION.SDK_INT >= 23) {
                active = manager.getActiveNetwork();
            } else {
                Network[] networks = manager.getAllNetworks();
                for (Network candidate : networks) {
                    NetworkInfo info = manager.getNetworkInfo(candidate);
                    if (info != null && info.isConnected()) {
                        active = candidate;
                        break;
                    }
                }
            }
        } catch (RuntimeException ignored) {
            // Some vendor implementations do not expose a usable active Network.
        }
        if (active == null) return "No active network capabilities are available.";
        NetworkCapabilities capabilities = manager.getNetworkCapabilities(active);
        if (capabilities == null) return "The active network has no reported capability details.";
        StringBuilder names = new StringBuilder();
        addTransport(names, capabilities, NetworkCapabilities.TRANSPORT_WIFI, "Wi-Fi");
        addTransport(names, capabilities, NetworkCapabilities.TRANSPORT_CELLULAR, "cellular");
        addTransport(names, capabilities, NetworkCapabilities.TRANSPORT_ETHERNET, "Ethernet");
        addTransport(names, capabilities, NetworkCapabilities.TRANSPORT_BLUETOOTH, "Bluetooth");
        if (names.length() == 0) return "Android reports an active network with no recognized transport.";
        return "Active network transports: " + names + ".";
    }

    @TargetApi(21)
    private static void addTransport(StringBuilder names, NetworkCapabilities capabilities, int value, String label) {
        if (!capabilities.hasTransport(value)) return;
        if (names.length() > 0) names.append(", ");
        names.append(label);
    }

    private static String transportName(int type) {
        switch (type) {
            case ConnectivityManager.TYPE_WIFI: return "Wi-Fi";
            case ConnectivityManager.TYPE_MOBILE: return "cellular";
            case ConnectivityManager.TYPE_ETHERNET: return "Ethernet";
            case ConnectivityManager.TYPE_BLUETOOTH: return "Bluetooth";
            default: return "other";
        }
    }

    private void collectNemesisChecks(List<Check> result) {
        File binary = new File(NEMESIS_BINARY);
        if (!binary.isFile() || !binary.canExecute()) {
            result.add(new Check("collector_available", "nemesis", "unsupported", "The installed NEMESIS command is unavailable; privileged diagnostics were not started."));
            return;
        }

        final Process process;
        try {
            // Fixed executable, arguments, and script path. Never append UI, Intent, or environment data.
            process = new ProcessBuilder(NEMESIS_BINARY, "root", "-c", COLLECTOR_COMMAND).redirectErrorStream(true).start();
            activeProcess = process;
        } catch (IOException e) {
            result.add(new Check("collector_launch", "nemesis", "failed", "The NEMESIS diagnostics command could not be started."));
            return;
        } catch (SecurityException e) {
            result.add(new Check("collector_launch", "nemesis", "permission_denied", "The platform denied the NEMESIS diagnostics command."));
            return;
        }

        final AtomicBoolean timedOut = new AtomicBoolean(false);
        Timer timer = new Timer("diagnostics-timeout", true);
        timer.schedule(new TimerTask() {
            @Override public void run() {
                timedOut.set(true);
                process.destroy();
            }
        }, COLLECTOR_TIMEOUT_MS);

        int chars = 0;
        int accepted = 0;
        boolean malformed = false;
        boolean sawEndMarker = false;
        try {
            BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream(), "UTF-8"));
            String line;
            while ((line = readBoundedLine(reader)) != null) {
                chars += line.length() + 1;
                if (chars > MAX_OUTPUT_CHARS || line.length() > MAX_LINE_CHARS) {
                    malformed = true;
                    process.destroy();
                    break;
                }
                if (sawEndMarker) {
                    malformed = true;
                    process.destroy();
                    break;
                }
                Check parsed = parseCheck(line);
                if (parsed == null) {
                    malformed = true;
                    continue;
                }
                if ("collector_end".equals(parsed.id) && "collector".equals(parsed.source)
                        && "ok".equals(parsed.status) && "complete=1".equals(parsed.summary)) {
                    sawEndMarker = true;
                    continue;
                }
                if (accepted >= MAX_CHECKS || result.size() >= MAX_CHECKS - 1) {
                    malformed = true;
                    process.destroy();
                    break;
                }
                accepted++;
                upsertCheck(result, parsed);
                long now = System.currentTimeMillis();
                // Keep UI work bounded even when the collector emits rows in a tight loop.
                if (now - lastProgressAt >= 250L) {
                    lastProgressAt = now;
                    publishProgress(accepted);
                }
            }
        } catch (IOException e) {
            malformed = true;
            process.destroy();
        }

        int exitCode = -1;
        try {
            exitCode = process.waitFor();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            process.destroy();
        }
        timer.cancel();
        activeProcess = null;
        if (timedOut.get()) {
            upsertCheck(result, new Check("collector_timeout", "nemesis", "failed", "The NEMESIS collector exceeded the 120 second time limit."));
        } else if (malformed) {
            upsertCheck(result, new Check("collector_protocol", "nemesis", "failed", "Some collector output was incomplete or did not match the diagnostics format."));
        } else if (!sawEndMarker) {
            upsertCheck(result, new Check("collector_incomplete", "nemesis", "failed", "The collector ended without its completion marker; results may be incomplete."));
        } else if (accepted == 0) {
            upsertCheck(result, new Check("collector_result", "nemesis", "failed", "The collector returned no structured diagnostic results."));
        } else if (exitCode != 0) {
            upsertCheck(result, new Check("collector_exit", "nemesis", "failed", "The collector did not complete successfully."));
        }
    }

    private static String readBoundedLine(BufferedReader reader) throws IOException {
        StringBuilder line = new StringBuilder();
        int value;
        while ((value = reader.read()) != -1) {
            if (value == '\n') return line.toString();
            if (value != '\r') {
                if (line.length() >= MAX_LINE_CHARS) throw new IOException("line limit exceeded");
                line.append((char) value);
            }
        }
        return line.length() == 0 ? null : line.toString();
    }

    private Check parseCheck(String line) {
        try {
            JSONObject object = new JSONObject(line);
            if (object.length() != 4 || !object.has("id") || !object.has("source") || !object.has("status") || !object.has("summary")) return null;
            Object rawId = object.opt("id");
            Object rawSource = object.opt("source");
            Object rawStatus = object.opt("status");
            Object rawSummary = object.opt("summary");
            if (!(rawId instanceof String) || !(rawSource instanceof String) || !(rawStatus instanceof String) || !(rawSummary instanceof String)) return null;
            String id = (String) rawId;
            String source = (String) rawSource;
            String status = (String) rawStatus;
            String summary = (String) rawSummary;
            if (!TOKEN.matcher(id).matches() || !TOKEN.matcher(source).matches() || summary.length() == 0 || summary.length() > 512) return null;
            if (!("ok".equals(status) || "unsupported".equals(status) || "permission_denied".equals(status) || "failed".equals(status))) return null;
            if (!MACHINE_SUMMARY.matcher(summary).matches()) return null;
            if (IPV4_VALUE.matcher(summary).find() || IPV6_VALUE.matcher(summary).find() || MAC_VALUE.matcher(summary).find()) return null;
            String[] fields = summary.split(",");
            for (String field : fields) {
                int equals = field.indexOf('=');
                if (equals <= 0 || SENSITIVE_KEY.matcher(field.substring(0, equals)).matches()) return null;
            }
            return new Check(id, source, status, summary);
        } catch (JSONException e) {
            return null;
        }
    }

    private static void upsertCheck(List<Check> target, Check value) {
        for (int i = 0; i < target.size(); i++) {
            Check previous = target.get(i);
            if (previous.id.equals(value.id) && previous.source.equals(value.source)) {
                target.set(i, value);
                return;
            }
        }
        target.add(value);
    }

    private void publishProgress(final int count) {
        handler.post(new Runnable() {
            @Override public void run() {
                if (busy && activityStatus != null && !isFinishing()) {
                    activityStatus.setText("Capturing " + activePhase + " · received " + count + " collector rows");
                }
            }
        });
    }

    private void showResults(List<Check> result, Capture capture, boolean saved) {
        checks.clear();
        checks.addAll(result);
        busy = false;
        activeProcess = null;
        handler.removeCallbacks(elapsedUpdater);
        refreshButton.setEnabled(historyAvailable && captures.size() < MAX_HISTORY);
        exportButton.setEnabled(!checks.isEmpty());
        int issues = 0;
        boolean incomplete = false;
        for (Check check : checks) {
            if ("failed".equals(check.status) || "permission_denied".equals(check.status)) issues++;
            if (check.id.startsWith("collector_") && "failed".equals(check.status)) incomplete = true;
        }
        if (incomplete) {
            activityStatus.setText(getString(R.string.diagnostics_incomplete, issues, generatedAt) + " · " + capture.phase);
        } else {
            activityStatus.setText(getString(R.string.diagnostics_complete, checks.size(), issues, generatedAt) + " · " + capture.phase);
        }
        if (!saved) activityStatus.setText("Capture finished but was not saved: " + (historyError == null ? "private storage failed" : historyError));
        report.setText(renderChecks(checks));
        refreshHistorySelector(0);
        exportButton.setEnabled(!captures.isEmpty());
    }

    private static String renderChecks(List<Check> values) {
        StringBuilder text = new StringBuilder();
        for (Check check : values) {
            text.append(check.status.toUpperCase(Locale.US)).append(" · ").append(check.source).append(" / ").append(check.id).append("\n")
                .append(check.summary).append("\n\n");
        }
        text.append("This report omits IP addresses, MAC addresses, Wi-Fi names, and credentials. It does not probe hosts or change network settings.");
        return text.toString();
    }

    private void beginExport() {
        if (busy || exporting || captures.isEmpty()) return;
        Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("application/json");
        intent.putExtra(Intent.EXTRA_TITLE, "nemesis-vehicle-captures.json");
        try {
            startActivityForResult(intent, REQUEST_EXPORT);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "No document provider is available for export.", Toast.LENGTH_LONG).show();
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQUEST_EXPORT || resultCode != RESULT_OK || data == null) return;
        Uri destination = data.getData();
        if (destination == null) {
            Toast.makeText(this, "The selected destination is unavailable.", Toast.LENGTH_LONG).show();
            return;
        }
        exporting = true;
        refreshButton.setEnabled(false);
        exportButton.setEnabled(false);
        activityStatus.setText("Exporting all saved captures…");
        worker.execute(new Runnable() {
            @Override public void run() {
                String outcome = "Diagnostics exported.";
                try {
                    JSONObject json = new JSONObject();
                    json.put("schema_version", 2);
                    JSONArray exported = new JSONArray();
                    synchronized (captures) {
                        for (Capture capture : captures) exported.put(capture.toJson());
                    }
                    json.put("captures", exported);
                    OutputStream stream = getContentResolver().openOutputStream(destination);
                    if (stream == null) throw new IOException("No output stream");
                    try (OutputStreamWriter writer = new OutputStreamWriter(stream, "UTF-8")) {
                        writer.write(json.toString(2));
                        writer.write("\n");
                    }
                } catch (IOException e) {
                    outcome = "The selected destination could not be written.";
                } catch (JSONException e) {
                    outcome = "The diagnostic report could not be encoded.";
                } catch (SecurityException e) {
                    outcome = "The selected destination denied access.";
                }
                final String message = outcome;
                handler.post(new Runnable() {
                    @Override public void run() {
                        exporting = false;
                        activityStatus.setText(message);
                        refreshButton.setEnabled(historyAvailable && captures.size() < MAX_HISTORY);
                        exportButton.setEnabled(!captures.isEmpty());
                        Toast.makeText(MainActivity.this, message, "Diagnostics exported.".equals(message) ? Toast.LENGTH_SHORT : Toast.LENGTH_LONG).show();
                    }
                });
            }
        });
    }

    private boolean persistCapture(Capture capture) {
        synchronized (captures) {
            if (!historyAvailable || captures.size() >= MAX_HISTORY) {
                historyError = historyAvailable ? "history is full" : historyError;
                return false;
            }
            captures.add(capture);
            try {
                writeHistoryLocked();
                historyError = null;
                return true;
            } catch (Exception e) {
                captures.remove(captures.size() - 1);
                historyError = "private history could not be written";
                return false;
            }
        }
    }

    private void loadHistory() {
        File file = new File(getFilesDir(), HISTORY_FILE);
        if (!file.exists()) return;
        try {
            byte[] bytes = new byte[(int) Math.min(file.length(), MAX_HISTORY_BYTES)];
            java.io.FileInputStream input = new java.io.FileInputStream(file);
            int offset = 0;
            try {
                while (offset < bytes.length) {
                    int count = input.read(bytes, offset, bytes.length - offset);
                    if (count < 0) break;
                    offset += count;
                }
            } finally { input.close(); }
            if (offset != file.length()) throw new IOException("History size is invalid");
            JSONObject root = new JSONObject(new String(bytes, 0, offset, "UTF-8"));
            if (root.optInt("schema_version", -1) != 2) throw new JSONException("Unsupported history schema");
            JSONArray array = root.getJSONArray("captures");
            if (array.length() > MAX_HISTORY) throw new JSONException("History exceeds capture limit");
            for (int i = 0; i < array.length(); i++) captures.add(Capture.fromJson(array.getJSONObject(i)));
        } catch (Exception e) {
            captures.clear();
            historyAvailable = false;
            historyError = "saved history could not be read; it has been preserved";
        }
    }

    private void writeHistoryLocked() throws IOException, JSONException {
        JSONObject root = new JSONObject();
        root.put("schema_version", 2);
        JSONArray array = new JSONArray();
        for (Capture capture : captures) array.put(capture.toJson());
        root.put("captures", array);
        File target = new File(getFilesDir(), HISTORY_FILE);
        File temporary = new File(getFilesDir(), HISTORY_FILE + ".tmp");
        byte[] bytes = (root.toString() + "\n").getBytes("UTF-8");
        if (bytes.length > MAX_HISTORY_BYTES) throw new IOException("History size limit exceeded");
        FileOutputStream stream = new FileOutputStream(temporary);
        try {
            stream.write(bytes);
            stream.getFD().sync();
        } finally { stream.close(); }
        if (!temporary.renameTo(target)) {
            temporary.delete();
            throw new IOException("History commit failed");
        }
    }

    private void refreshHistorySelector(int selectedPosition) {
        if (historySelector == null) return;
        List<String> labels = new ArrayList<String>();
        labels.add("Current capture");
        synchronized (captures) {
            for (int i = captures.size() - 1; i >= 0; i--) {
                Capture capture = captures.get(i);
                labels.add(capture.phase + " · " + capture.generatedAt + " · " + capture.captureId.substring(0, 8));
            }
        }
        ArrayAdapter<String> adapter = new ArrayAdapter<String>(this, android.R.layout.simple_spinner_item, labels);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        historySelector.setAdapter(adapter);
        historySelector.setSelection(Math.min(selectedPosition, labels.size() - 1));
        deleteButton.setEnabled(false);
        exportButton.setEnabled(!captures.isEmpty());
    }

    private void confirmDeleteSelectedCapture() {
        int position = historySelector.getSelectedItemPosition();
        if (position <= 0 || busy || !historyAvailable) return;
        final int index = captures.size() - position;
        if (index < 0 || index >= captures.size()) return;
        new AlertDialog.Builder(this)
                .setTitle("Delete saved capture?")
                .setMessage("This permanently removes the selected capture from this device's private history.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Delete", (dialog, which) -> {
                    synchronized (captures) {
                        Capture removed = captures.remove(index);
                        try {
                            writeHistoryLocked();
                            historyError = null;
                        } catch (Exception e) {
                            captures.add(index, removed);
                            historyError = "private history could not be updated";
                            activityStatus.setText("Delete failed: saved history could not be updated.");
                            return;
                        }
                    }
                    report.setText("Saved capture deleted.");
                    refreshHistorySelector(0);
                    updateIdleStatus();
                }).show();
    }

    private void updateIdleStatus() {
        if (!historyAvailable) {
            activityStatus.setText("Saved history is unavailable and has been preserved. " + historyError);
            refreshButton.setEnabled(false);
            return;
        }
        activityStatus.setText("Ready · " + captures.size() + "/" + MAX_HISTORY + " captures saved · capture only when requested");
        refreshButton.setEnabled(captures.size() < MAX_HISTORY);
        exportButton.setEnabled(!captures.isEmpty());
    }

    private static String isoTimestamp() {
        java.text.SimpleDateFormat format = new java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US);
        format.setTimeZone(TimeZone.getTimeZone("UTC"));
        return format.format(new Date());
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacks(elapsedUpdater);
        Process process = activeProcess;
        if (process != null) process.destroy();
        worker.shutdownNow();
        super.onDestroy();
    }

    private int dp(int value) { return (int) (value * getResources().getDisplayMetrics().density + 0.5f); }

    private static final class Check {
        final String id;
        final String source;
        final String status;
        final String summary;

        Check(String id, String source, String status, String summary) {
            this.id = id;
            this.source = source;
            this.status = status;
            this.summary = summary;
        }

        JSONObject toJson() throws JSONException {
            JSONObject object = new JSONObject();
            object.put("id", id);
            object.put("source", source);
            object.put("status", status);
            object.put("summary", summary);
            return object;
        }

        static Check fromJson(JSONObject object) throws JSONException {
            if (object.length() != 4) throw new JSONException("Invalid check row");
            String id = object.getString("id");
            String source = object.getString("source");
            String status = object.getString("status");
            String summary = object.getString("summary");
            if (!TOKEN.matcher(id).matches() || !TOKEN.matcher(source).matches() || summary.length() == 0 || summary.length() > 512) throw new JSONException("Invalid check row");
            if (!("ok".equals(status) || "unsupported".equals(status) || "permission_denied".equals(status) || "failed".equals(status))) throw new JSONException("Invalid check status");
            if (IPV4_VALUE.matcher(summary).find() || IPV6_VALUE.matcher(summary).find() || MAC_VALUE.matcher(summary).find()) throw new JSONException("Sensitive check value");
            return new Check(id, source, status, summary);
        }
    }

    private static final class Capture {
        final String captureId;
        final String phase;
        final String generatedAt;
        final List<Check> checks;

        Capture(String captureId, String phase, String generatedAt, List<Check> checks) {
            this.captureId = captureId;
            this.phase = phase;
            this.generatedAt = generatedAt;
            this.checks = new ArrayList<Check>(checks);
        }

        JSONObject toJson() throws JSONException {
            JSONObject object = new JSONObject();
            object.put("capture_id", captureId);
            object.put("phase", phase);
            object.put("generated_at", generatedAt);
            JSONArray rows = new JSONArray();
            for (Check check : checks) rows.put(check.toJson());
            object.put("checks", rows);
            return object;
        }

        static Capture fromJson(JSONObject object) throws JSONException {
            if (object.length() != 4) throw new JSONException("Invalid capture record");
            String captureId = object.getString("capture_id");
            String phase = object.getString("phase");
            String generatedAt = object.getString("generated_at");
            if (!UUID_PATTERN.matcher(captureId).matches() || !isAllowedPhase(phase) || generatedAt.length() > 32) throw new JSONException("Invalid capture metadata");
            JSONArray rows = object.getJSONArray("checks");
            if (rows.length() > MAX_CHECKS) throw new JSONException("Capture row limit exceeded");
            List<Check> checks = new ArrayList<Check>();
            for (int i = 0; i < rows.length(); i++) checks.add(Check.fromJson(rows.getJSONObject(i)));
            return new Capture(captureId, phase, generatedAt, checks);
        }

        private static boolean isAllowedPhase(String phase) {
            return "initial".equals(phase) || "carplay_connected".equals(phase)
                    || "comma_wifi_attempt".equals(phase) || "simultaneous".equals(phase);
        }
    }

    private static final Pattern UUID_PATTERN = Pattern.compile("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}");
}
