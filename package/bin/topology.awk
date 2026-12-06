# Sanitize already captured `ip route` / `ip rule` text into bounded JSONL.
# Usage: awk -v family=4|6 -v kind=routes|rules -f package/bin/topology.awk
# Only numeric metadata and coarse allowlisted enums leave this parser.
# Interface classification is a conservative name-hint mapping; names never leave.
BEGIN {
    if (family != "4" && family != "6") family = "4"
    if (kind != "routes" && kind != "rules" && kind != "addresses") kind = "routes"
    limit = 11 # reserve the twelfth row for aggregate/truncation metadata
    prefix = (family == "4" ? "ipv4" : "ipv6")
    singular = (kind == "routes" ? "route" : (kind == "rules" ? "rule" : "address"))
    count = total = defaults = specifics = 0
    local_tables = main_tables = default_tables = numeric_tables = 0
    address_groups = address_total = 0
    wifi = cellular = ethernet = other = 0
}
function emit(id, summary) {
    printf "{\"id\":\"%s\",\"source\":\"ip\",\"status\":\"ok\",\"summary\":\"%s\"}\n", id, summary
}
function validnum(s) { return s ~ /^[0-9]+$/ }
function numeric(s) { sub(/^0+/, "", s); return (s == "" ? "0" : s) }
function table_value(s) {
    if (s == "local") return "255"
    if (s == "main") return "254"
    if (s == "default") return "253"
    if (validnum(s) && length(s) <= 10) return numeric(s)
    return "unknown"
}
function role_of(s) {
    if (s == "") return "none"
    if (s ~ /^(wlan|wifi)/) return "wifi"
    if (s ~ /^(rmnet|ccmni|pdp)/) return "cellular"
    if (s ~ /^(eth|usb)/) return "ethernet"
    if (s ~ /^[a-zA-Z0-9_.-]+$/) return "other"
    return "unknown"
}
function prefix_len(dst, slash, n, max) {
    if (dst == "default") return "0"
    slash = index(dst, "/")
    if (!slash) return (family == "4" ? "32" : "128")
    n = substr(dst, slash + 1)
    max = (family == "4" ? 32 : 128)
    if (!validnum(n) || length(n) > 3 || (n + 0) > max) return "unknown"
    return numeric(n)
}
function hexpart(s) {
    if (s ~ /^0[xX][0-9a-fA-F]+$/ && length(s) <= 10) {
        sub(/^0[xX]/, "", s); return "0x" tolower(s)
    }
    if (validnum(s) && length(s) <= 8) return "0x" sprintf("%x", s + 0)
    return "unknown"
}
# Missing fwmark masks stay unknown: iproute text may omit a mask and its
# effective default depends on the mark width / iproute representation.
function hexmark(s, slash, m, mask) {
    slash = index(s, "/")
    m = (slash ? substr(s, 1, slash - 1) : s)
    mask = (slash ? substr(s, slash + 1) : "unknown")
    MARK = hexpart(m)
    MASK = (slash ? hexpart(mask) : "unknown")
}
{
    total++
    line = $0
    sub(/^[[:space:]]+/, "", line); sub(/[[:space:]]+$/, "", line)
    if (line == "") next
    n = split(line, a, /[[:space:]]+/)
    if (kind == "addresses") {
        ifindex = ""; af = ""; addr = ""
        for (i = 1; i <= n; i++) {
            if (a[i] ~ /^[0-9]+:$/ && length(a[i]) <= 10) ifindex = numeric(substr(a[i], 1, length(a[i])-1))
            if (a[i] == "inet") { af = "4"; if (i < n) addr = a[i+1] }
            else if (a[i] == "inet6") { af = "6"; if (i < n) addr = a[i+1] }
        }
        if (ifindex == "" || af != family || addr == "") next
        slash = index(addr, "/")
        if (!slash) next
        host = substr(addr, 1, slash-1); plen = substr(addr, slash+1)
        maxplen = (family == "4" ? 32 : 128)
        if (!validnum(plen) || (plen+0) > maxplen || length(plen) > 3) next
        validaddr = 0
        if (family == "4" && host ~ /^[0-9.]+$/) {
            pieces = split(host, octets, /\./)
            if (pieces == 4) { validaddr = 1; for (j=1; j<=4; j++) if (!validnum(octets[j]) || length(octets[j]) > 3 || octets[j]+0 > 255) validaddr = 0 }
        } else if (family == "6" && host ~ /^[0-9a-fA-F:.]+$/ && host ~ /:/) validaddr = 1
        if (!validaddr) next
        key = ifindex ":" numeric(plen)
        if (!(key in address_seen)) { address_seen[key] = 1; address_order[++address_groups] = key; address_counts[key] = 0 }
        address_counts[key]++; address_total++
        next
    }
    if (kind == "routes") {
        # In `ip route show table all`, omitted table means the native main table.
        typ = "unicast"; dst = ""; table = "254"; metric = "unknown"; dev = ""
        start = 1
        if (a[1] ~ /^(unicast|local|broadcast|multicast|throw|unreachable|prohibit|blackhole|nat|anycast)$/) { typ = a[1]; start = 2 }
        if (a[start] == "default") dst = "default"
        else if (a[start] ~ /^[^[:space:]]+$/) dst = a[start]
        for (i = 1; i <= n; i++) {
            if (a[i] == "table" && i < n) table = table_value(a[i+1])
            if (a[i] == "dev" && i < n) dev = a[i+1]
            if (a[i] == "metric" && i < n && validnum(a[i+1]) && length(a[i+1]) <= 10) metric = numeric(a[i+1])
        }
        if (dst == "") next
        route_kind = (dst == "default" ? "default" : "specific")
        if (route_kind == "default") defaults++; else specifics++
        if (table == "255") local_tables++
        else if (table == "254") main_tables++
        else if (table == "253") default_tables++
        else if (table != "unknown") numeric_tables++
        role = role_of(dev)
        if (role == "wifi") wifi++
        else if (role == "cellular") cellular++
        else if (role == "ethernet") ethernet++
        else if (role == "other") other++
        count++
        if (count <= limit) {
            summary = "type=" typ ",route=" route_kind ",table=" table ",prefix=" prefix_len(dst) ",metric=" metric ",iface=" role
            emit(prefix "_route_" count, summary)
        }
    } else {
        priority = "unknown"; table = "unknown"; mark = "none"; mask = "none"
        has_iif = has_oif = has_from = has_to = 0
        if (a[1] ~ /^[0-9]+:$/) { priority = numeric(substr(a[1], 1, length(a[1])-1)) }
        for (i = 1; i <= n; i++) {
            if ((a[i] == "lookup" || a[i] == "table") && i < n) table = table_value(a[i+1])
            if (a[i] == "fwmark" && i < n) { hexmark(a[i+1]); mark = MARK; mask = MASK }
            if (a[i] == "iif") has_iif = 1
            if (a[i] == "oif") has_oif = 1
            if (a[i] == "from") has_from = 1
            if (a[i] == "to") has_to = 1
        }
        if (priority == "unknown" && n == 0) next
        count++
        if (count <= limit) {
            summary = "priority=" priority ",table=" table ",mark=" mark ",mask=" mask ",iif=" has_iif ",oif=" has_oif ",from=" has_from ",to=" has_to
            emit(prefix "_rule_" count, summary)
        }
    }
}
END {
    if (kind == "addresses") {
        emitted = (address_groups < limit ? address_groups : limit)
        for (g = 1; g <= emitted; g++) {
            split(address_order[g], parts, ":")
            emit(prefix "_address_" g, "ifindex=" parts[1] ",family=" family ",prefix=" parts[2] ",count=" address_counts[address_order[g]])
        }
        truncated = (address_groups > limit ? 1 : 0)
        emit(prefix "_address_summary", "groups=" address_groups ",observed=" address_total ",truncated=" truncated)
        exit
    }
    truncated = (count > limit ? 1 : 0)
    if (kind == "routes") {
        summary = "entries=" count ",default=" defaults ",specific=" specifics ",table_local=" local_tables ",table_main=" main_tables ",table_default=" default_tables ",table_numeric=" numeric_tables ",wifi=" wifi ",cellular=" cellular ",ethernet=" ethernet ",other=" other ",truncated=" truncated
    } else {
        summary = "entries=" count ",truncated=" truncated
    }
    emit(prefix "_" singular "s_summary", summary)
}
