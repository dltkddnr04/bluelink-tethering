package com.nemesis.bluelinktethering;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.ActivityNotFoundException;
import android.net.ConnectivityManager;
import android.net.NetworkInfo;
import android.os.Bundle;
import android.net.Uri;
import android.text.method.ScrollingMovementMethod;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.net.SocketException;
import java.text.SimpleDateFormat;
import java.util.Collections;
import java.util.Date;
import java.util.Enumeration;
import java.util.Locale;

/** Public-API-only, read-only network snapshot for supported Android devices. */
public final class MainActivity extends Activity {
    private static final int REQUEST_EXPORT = 19;
    private TextView report;

    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);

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
        root.addView(subtitle, new LinearLayout.LayoutParams(-1, dp(32)));

        Button refresh = new Button(this);
        refresh.setText(R.string.refresh_snapshot);
        root.addView(refresh, new LinearLayout.LayoutParams(-1, dp(54)));

        Button export = new Button(this);
        export.setText(R.string.export_json);
        root.addView(export, new LinearLayout.LayoutParams(-1, dp(54)));

        report = new TextView(this);
        report.setTextColor(0xffd6e2e8);
        report.setTextSize(15);
        report.setLineSpacing(dp(3), 1.0f);
        report.setPadding(dp(4), dp(12), dp(4), dp(24));
        report.setMovementMethod(new ScrollingMovementMethod());
        ScrollView scroll = new ScrollView(this);
        scroll.addView(report);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));

        setContentView(root);
        refresh.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View view) { refreshSnapshot(); }
        });
        export.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View view) { beginExport(); }
        });
        refreshSnapshot();
    }

    private void beginExport() {
        Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("application/json");
        intent.putExtra(Intent.EXTRA_TITLE, "nemesis-network-diagnostics.json");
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
        try {
            JSONObject json = new JSONObject();
            json.put("format", "nemesis-network-diagnostics-v1");
            json.put("report", report.getText().toString());
            OutputStream stream = getContentResolver().openOutputStream(destination);
            if (stream == null) throw new IOException("Destination could not be opened");
            try (OutputStreamWriter writer = new OutputStreamWriter(stream, "UTF-8")) {
                writer.write(json.toString(2));
                writer.write("\n");
            }
            Toast.makeText(this, "Diagnostics exported.", Toast.LENGTH_SHORT).show();
        } catch (IOException e) {
            Toast.makeText(this, "Export failed: " + safe(e.getMessage()), Toast.LENGTH_LONG).show();
        } catch (JSONException e) {
            Toast.makeText(this, "Could not encode the report as JSON.", Toast.LENGTH_LONG).show();
        } catch (SecurityException e) {
            Toast.makeText(this, "The selected destination denied access.", Toast.LENGTH_LONG).show();
        }
    }

    private void refreshSnapshot() {
        StringBuilder out = new StringBuilder();
        out.append("OBSERVED AT\n").append(timestamp()).append("\n\n");
        appendConnectivity(out);
        appendInterfaces(out);
        out.append("\nNOT EXPOSED TO THIS APP\n")
           .append("AP owner: unsupported. Public Android APIs available to an ordinary app do not identify the process or service that owns an active access point.\n\n")
           .append("Connected AP clients and DHCP leases: unsupported. They are not provided to ordinary apps through the public Android API.\n\n")
           .append("Upstream authorization: unsupported. A connected network, route, or DNS configuration does not prove that general internet sharing is authorized.\n\n")
           .append("This screen does not probe hosts, alter network settings, enable tethering, or claim that internet access works.");
        report.setText(out.toString());
    }

    private void appendConnectivity(StringBuilder out) {
        out.append("CONNECTIVITY\n");
        try {
            ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (manager == null) {
                out.append("Connectivity service unavailable.\n\n");
                return;
            }
            NetworkInfo active = manager.getActiveNetworkInfo();
            if (active == null) {
                out.append("No active network reported.\n\n");
                return;
            }
            out.append("Active type: ").append(safe(active.getTypeName())).append("\n")
               .append("State: ").append(safe(active.getState().toString())).append("\n")
               .append("Connected: ").append(active.isConnected() ? "yes" : "no").append("\n")
               .append("Available: ").append(active.isAvailable() ? "yes" : "no").append("\n\n");
        } catch (SecurityException e) {
            out.append("Connectivity snapshot denied by platform policy.\n\n");
        } catch (RuntimeException e) {
            out.append("Connectivity snapshot failed: ").append(safe(e.getMessage())).append("\n\n");
        }
    }

    private void appendInterfaces(StringBuilder out) {
        out.append("VISIBLE NETWORK INTERFACES\n");
        try {
            Enumeration<NetworkInterface> all = NetworkInterface.getNetworkInterfaces();
            if (all == null) {
                out.append("No interfaces returned by the platform.\n");
                return;
            }
            boolean found = false;
            for (NetworkInterface network : Collections.list(all)) {
                boolean up;
                try {
                    up = network.isUp();
                } catch (SocketException e) {
                    continue;
                }
                if (!up) continue;
                found = true;
                out.append(network.getName());
                if (network.getDisplayName() != null && !network.getDisplayName().equals(network.getName())) {
                    out.append(" ( ").append(network.getDisplayName()).append(" )");
                }
                out.append(" · up");
                if (network.isLoopback()) out.append(" · loopback");
                if (network.isPointToPoint()) out.append(" · point-to-point");
                out.append("\n");
                for (InterfaceAddress item : network.getInterfaceAddresses()) {
                    InetAddress address = item.getAddress();
                    if (address == null) continue;
                    out.append("  ").append(address.getHostAddress())
                       .append("/").append(item.getNetworkPrefixLength()).append("\n");
                }
            }
            if (!found) out.append("No up interfaces returned by the platform.\n");
        } catch (SocketException e) {
            out.append("Interface enumeration failed: ").append(safe(e.getMessage())).append("\n");
        } catch (SecurityException e) {
            out.append("Interface enumeration denied by platform policy.\n");
        } catch (RuntimeException e) {
            out.append("Interface enumeration failed: ").append(safe(e.getMessage())).append("\n");
        }
    }

    private static String timestamp() {
        return new SimpleDateFormat("yyyy-MM-dd HH:mm:ss z", Locale.US).format(new Date());
    }

    private static String safe(String value) { return value == null ? "unknown" : value; }
    private int dp(int value) { return (int) (value * getResources().getDisplayMetrics().density + 0.5f); }
}
