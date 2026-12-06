#!/system/bin/sh
# Fixed, read-only diagnostics for a rooted Android/NEMESIS launch. Android 19
# may omit newer tools; every probe is bounded by `timeout` and summarized.
# Never prints command output, addresses, MACs, process arguments, or file data.

emit() {
    # All arguments are fixed identifiers, enumerated states, or numeric/coarse
    # summaries produced below. JSON strings therefore need no dynamic escaping.
    printf '{"id":"%s","source":"%s","status":"%s","summary":"%s"}\n' "$1" "$2" "$3" "$4"
}

end_record() { emit collector_end collector ok complete=1; }

if [ "$#" -ne 0 ]; then
    emit invocation shell failed args=unsupported
    end_record
    exit 2
fi

# Ignore launcher-provided PATH contents. These are the only executable
# directories used by the Android package and platform image.
PATH=/system/bin:/system/xbin:/data/nemesis/bin
LC_ALL=C
export PATH LC_ALL

# The fixture tests provide mock id/getprop binaries via PATH. Normal runs must
# be root on Android; this prevents accidental probing of a development host.
uid=$(id -u 2>/dev/null)
if [ "$uid" != 0 ]; then
    emit host_guard shell permission_denied root_required=1
    end_record
    exit 0
fi
if ! command -v getprop >/dev/null 2>&1; then
    emit host_guard shell unsupported android_required=1
    end_record
    exit 0
fi
TIMEOUT_KIND=command
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_BIN=$(command -v timeout)
elif [ -x /system/bin/busybox ]; then
    TIMEOUT_KIND=busybox
    TIMEOUT_BIN=/system/bin/busybox
elif [ -x /data/nemesis/apps/korea.projection/bin/busybox ]; then
    # Fixed package path used by Korea Projection on Android 19; this binary is
    # optional and may be unavailable due to ABI or mount restrictions.
    TIMEOUT_KIND=busybox
    TIMEOUT_BIN=/data/nemesis/apps/korea.projection/bin/busybox
else
    emit host_guard shell unsupported timeout_required=1
    end_record
    exit 0
fi
if [ "$TIMEOUT_KIND" = busybox ]; then
    "$TIMEOUT_BIN" timeout 2 true >/dev/null 2>&1 || { emit host_guard shell unsupported timeout_required=1; end_record; exit 0; }
    sdk=$("$TIMEOUT_BIN" timeout 2 getprop ro.build.version.sdk 2>/dev/null)
else
    "$TIMEOUT_BIN" 2 true >/dev/null 2>&1 || { emit host_guard shell unsupported timeout_required=1; end_record; exit 0; }
    sdk=$("$TIMEOUT_BIN" 2 getprop ro.build.version.sdk 2>/dev/null)
fi
if [ -z "$sdk" ]; then
    emit host_guard shell unsupported android_required=1
    end_record
    exit 0
fi
AWK_KIND=command
if command -v awk >/dev/null 2>&1; then
    AWK_BIN=$(command -v awk)
elif [ -x /system/bin/busybox ]; then
    AWK_KIND=busybox
    AWK_BIN=/system/bin/busybox
elif [ -x /data/nemesis/apps/korea.projection/bin/busybox ]; then
    AWK_KIND=busybox
    AWK_BIN=/data/nemesis/apps/korea.projection/bin/busybox
else
    emit host_guard shell unsupported awk_required=1
    end_record
    exit 0
fi
awk() { if [ "$AWK_KIND" = busybox ]; then "$AWK_BIN" awk "$@"; else "$AWK_BIN" "$@"; fi; }
if [ "$AWK_KIND" = busybox ]; then
    "$AWK_BIN" awk 'BEGIN { exit 0 }' >/dev/null 2>&1 || { emit host_guard shell unsupported awk_required=1; end_record; exit 0; }
else
    "$AWK_BIN" 'BEGIN { exit 0 }' >/dev/null 2>&1 || { emit host_guard shell unsupported awk_required=1; end_record; exit 0; }
fi

# Count only. Never place captured command output in emitted summaries.
line_count() { printf '%s\n' "$1" | awk 'NF { n++ } END { print n+0 }'; }
count_pattern() { printf '%s\n' "$1" | awk -v p="$2" '$0 ~ p { n++ } END { print n+0 }'; }

TOPOLOGY_FILE=/data/nemesis/apps/5w.bluelink.tethering/bin/topology.awk

emit_topology() {
    if [ "$3" != ok ]; then
        emit "ipv${1}_${2}_detail" ip "$3" reason=query_unavailable
    elif [ ! -r "$TOPOLOGY_FILE" ]; then
        emit "ipv${1}_${2}_detail" ip unsupported reason=parser_unavailable
    elif rows=$(printf '%s\n' "$4" | awk -v family="$1" -v kind="$2" -f "$TOPOLOGY_FILE" 2>/dev/null); then
        printf '%s\n' "$rows"
    else
        emit "ipv${1}_${2}_detail" ip failed reason=parser_failed
    fi
}

# Fixed allowlisted command wrapper. It is only called below with literal argv
# supplied by this script; the launcher accepts no command or probe arguments.
run_capture() {
    RUN_STATUS=ok
    RUN_TEXT=
    if ! command -v "$1" >/dev/null 2>&1; then
        RUN_STATUS=unsupported
        return 0
    fi
    if [ "$TIMEOUT_KIND" = busybox ]; then
        RUN_TEXT=$("$TIMEOUT_BIN" timeout 2 "$@" 2>/dev/null)
    else
        RUN_TEXT=$("$TIMEOUT_BIN" 2 "$@" 2>/dev/null)
    fi
    RUN_RC=$?
    if [ "$RUN_RC" -ne 0 ]; then
        if [ "$RUN_RC" -eq 124 ] || [ "$RUN_RC" -eq 137 ]; then
            RUN_STATUS=failed
        elif [ "$RUN_RC" -eq 126 ]; then
            RUN_STATUS=permission_denied
        else
            RUN_STATUS=failed
        fi
    fi
}

# Android's ndc reports a response code in stdout and can exit zero even when
# netd rejected a request. Only the AOSP success response is treated as data;
# unsupported/invalid-command responses become explicit unsupported probes.
run_ndc_capture() {
    NDC_EXPECTED=$1
    shift
    run_capture ndc "$@"
    [ "$RUN_STATUS" = ok ] || return 0
    NDC_CODE=$(printf '%s\n' "$RUN_TEXT" | awk 'NF { if ($1 ~ /^[0-9][0-9][0-9]$/) { print $1; exit } }')
    case "$NDC_CODE" in
        "$NDC_EXPECTED")
            RUN_TEXT=$(printf '%s\n' "$RUN_TEXT" | awk -v expected="$NDC_EXPECTED" '
                $1==expected {
                    out=""; start=2
                    if (start<=NF && $start ~ /^[0-9]+$/) start++
                    for (i=start;i<=NF;i++) out=out (out==""?"":" ") $i
                    if (out!="") print out
                }')
            ;;
        200)
            # A bare terminal success (optionally followed by a numeric serial)
            # is an empty list. Do not forward any unexpected payload.
            if ! printf '%s\n' "$RUN_TEXT" | awk 'NF && ($1!="200" || NF>2 || (NF==2 && $2 !~ /^[0-9]+$/)) { bad=1 } END { exit bad }'; then
                RUN_STATUS=failed
            fi
            RUN_TEXT=
            ;;
        111|112|210) RUN_STATUS=unsupported; RUN_TEXT=;;
        *) RUN_STATUS=failed; RUN_TEXT=;;
    esac
}

# Tool availability is reported as booleans, not paths or version strings.
for tool in ip iptables ip6tables iptables-save ip6tables-save iw ps pm dumpsys nemesis service getprop timeout ndc tr; do
    if command -v "$tool" >/dev/null 2>&1; then v=1; else v=0; fi
    case "$tool" in
        ip) ipv=$v;; iptables-save) iptv=$v;; ip6tables-save) ip6v=$v;; iw) iwv=$v;;
        ps) psv=$v;; pm) pmv=$v;; dumpsys) dumpv=$v;; nemesis) nemv=$v;; service) servicev=$v;; getprop) getv=$v;; timeout) timev=$v;; ndc) ndcv=$v;; tr) trv=$v;;
    esac
done
emit tools tools ok ip=$ipv,iptables_save=$iptv,ip6tables_save=$ip6v,iw=$iwv,ps=$psv,pm=$pmv,dumpsys=$dumpv,nemesis=$nemv,service=$servicev,getprop=$getv,timeout=$timev,ndc=$ndcv,tr=$trv

# Link inventory: interface names and hardware addresses are consumed only to
# derive counts and a coarse interface class.
run_capture ip -o link show
link_status=$RUN_STATUS
link_text=$RUN_TEXT
link_count=$(count_pattern "$link_text" '^[0-9]+:')
link_up=$(count_pattern "$link_text" '<UP[,>]|,UP[,>]')
if [ "$link_status" = ok ]; then emit links ip "$link_status" interfaces=$link_count,up=$link_up; else emit links ip "$link_status" interfaces=unknown,up=unknown; fi

run_capture ip -o -4 address show
a4status=$RUN_STATUS; a4text=$RUN_TEXT
run_capture ip -o -6 address show
a6status=$RUN_STATUS; a6text=$RUN_TEXT
a4=$(count_pattern "$a4text" '^[0-9]+:'); a6=$(count_pattern "$a6text" '^[0-9]+:')
as=ok; [ "$a4status" = ok ] || as=$a4status; [ "$a6status" = ok ] || { [ "$as" != ok ] || as=$a6status; }
[ "$a4status" = ok ] || a4=unknown; [ "$a6status" = ok ] || a6=unknown
emit addresses ip "$as" ipv4_records=$a4,ipv6_records=$a6
emit_topology 4 addresses "$a4status" "$a4text"
emit_topology 6 addresses "$a6status" "$a6text"

run_capture ip -4 route show table all
r4_status=$RUN_STATUS; r4_text=$RUN_TEXT
run_capture ip -6 route show table all
r6_status=$RUN_STATUS; r6_text=$RUN_TEXT
r4=$(line_count "$r4_text"); r6=$(line_count "$r6_text")
d4=$(count_pattern "$r4_text" '^default([[:space:]]|$)'); d6=$(count_pattern "$r6_text" '^default([[:space:]]|$)')
rt4=$(count_pattern "$r4_text" '(^|[[:space:]])table[[:space:]]+[0-9]+')
rt6=$(count_pattern "$r6_text" '(^|[[:space:]])table[[:space:]]+[0-9]+')
d4dev=none; d6dev=none
if [ "$d4" -gt 0 ]; then d4if=$(printf '%s\n' "$r4_text" | awk '/^default([[:space:]]|$)/ { for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit} }'); fi
if [ "$d6" -gt 0 ]; then d6if=$(printf '%s\n' "$r6_text" | awk '/^default([[:space:]]|$)/ { for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit} }'); fi
classify_if() {
    case "$1" in wlan*|wifi*|wlan[0-9]*) echo wifi;; rmnet*|ccmni*|pdp*) echo cellular;; eth*|usb*) echo ethernet;; "") echo none;; *) echo other;; esac
}
[ "$d4" -eq 0 ] || d4dev=$(classify_if "$d4if")
[ "$d6" -eq 0 ] || d6dev=$(classify_if "$d6if")
rs=ok; [ "$r4_status" = ok ] || rs=$r4_status; [ "$r6_status" = ok ] || { [ "$rs" != ok ] || rs=$r6_status; }
r4v=$r4; rt4v=$rt4; d4v=$d4; d4type=$d4dev; [ "$r4_status" = ok ] || { r4v=unknown; rt4v=unknown; d4v=unknown; d4type=unknown; }
r6v=$r6; rt6v=$rt6; d6v=$d6; d6type=$d6dev; [ "$r6_status" = ok ] || { r6v=unknown; rt6v=unknown; d6v=unknown; d6type=unknown; }
emit routes ip "$rs" ipv4=$r4v,ipv6=$r6v,tables4=$rt4v,tables6=$rt6v,default4=$d4v,default4_type=$d4type,default6=$d6v,default6_type=$d6type
emit_topology 4 routes "$r4_status" "$r4_text"
emit_topology 6 routes "$r6_status" "$r6_text"

run_capture ip -4 rule show
rule4_status=$RUN_STATUS; rule4_text=$RUN_TEXT
run_capture ip -6 rule show
rule6_status=$RUN_STATUS; rule6_text=$RUN_TEXT
rule4=$(line_count "$rule4_text"); rule6=$(line_count "$rule6_text")
mark4=$(count_pattern "$rule4_text" 'fwmark|fw-mask'); mark6=$(count_pattern "$rule6_text" 'fwmark|fw-mask')
table4=$(count_pattern "$rule4_text" 'lookup| table '); table6=$(count_pattern "$rule6_text" 'lookup| table ')
iifmark4=$(count_pattern "$rule4_text" 'fwmark.*iif|iif.*fwmark'); iifmark6=$(count_pattern "$rule6_text" 'fwmark.*iif|iif.*fwmark')
oifmark4=$(count_pattern "$rule4_text" 'fwmark.*oif|oif.*fwmark'); oifmark6=$(count_pattern "$rule6_text" 'fwmark.*oif|oif.*fwmark')
ms=ok; [ "$rule4_status" = ok ] || ms=$rule4_status; [ "$rule6_status" = ok ] || { [ "$ms" != ok ] || ms=$rule6_status; }
r4rule=$rule4; m4=$mark4; t4=$table4; rx4=$iifmark4; tx4=$oifmark4
r6rule=$rule6; m6=$mark6; t6=$table6; rx6=$iifmark6; tx6=$oifmark6
[ "$rule4_status" = ok ] || { r4rule=unknown; m4=unknown; t4=unknown; rx4=unknown; tx4=unknown; }
[ "$rule6_status" = ok ] || { r6rule=unknown; m6=unknown; t6=unknown; rx6=unknown; tx6=unknown; }
emit routing_rules ip "$ms" ipv4=$r4rule,ipv6=$r6rule,marks4=$m4,marks6=$m6,tables4=$t4,tables6=$t6,rx_marks4=$rx4,rx_marks6=$rx6,tx_marks4=$tx4,tx_marks6=$tx6
emit_topology 4 rules "$rule4_status" "$rule4_text"
emit_topology 6 rules "$rule6_status" "$rule6_text"

# Forwarding procfs values are single-bit state only.
read_forward() {
    value=unknown
    value_status=ok
    if [ -r "$1" ]; then
        IFS= read -r raw < "$1" 2>/dev/null
        case "$raw" in
            0|1) value=$raw;;
            2) if [ "${2-}" = allow_loose ]; then value=2; else value_status=failed; fi;;
            *) value_status=failed;;
        esac
    elif [ -e "$1" ]; then value_status=permission_denied
    else value_status=unsupported
    fi
}
read_forward /proc/sys/net/ipv4/ip_forward; f4=$value; f4s=$value_status
read_forward /proc/sys/net/ipv6/conf/all/forwarding; f6=$value; f6s=$value_status
fs=ok; [ "$f4s" = ok ] || fs=$f4s; [ "$f6s" = ok ] || { [ "$fs" != ok ] || fs=$f6s; }
emit forwarding proc "$fs" ipv4=$f4,ipv6=$f6

# Firewall commands read rules but only return aggregate row counts and coarse
# chain/policy indicators. No rule text, addresses, marks, or ports are emitted.
run_capture iptables-save
fw4_status=$RUN_STATUS; fw4_text=$RUN_TEXT
run_capture ip6tables-save
fw6_status=$RUN_STATUS; fw6_text=$RUN_TEXT
fw4=$(count_pattern "$fw4_text" '^-A '); fw6=$(count_pattern "$fw6_text" '^-A ')
chains4=$(count_pattern "$fw4_text" '^:[^ ]+'); chains6=$(count_pattern "$fw6_text" '^:[^ ]+')
filter4=$(count_pattern "$fw4_text" '^[*]filter$'); nat4=$(count_pattern "$fw4_text" '^[*]nat$'); mangle4=$(count_pattern "$fw4_text" '^[*]mangle$')
filter6=$(count_pattern "$fw6_text" '^[*]filter$'); nat6=$(count_pattern "$fw6_text" '^[*]nat$'); mangle6=$(count_pattern "$fw6_text" '^[*]mangle$')
fsw=ok; [ "$fw4_status" = ok ] || fsw=$fw4_status; [ "$fw6_status" = ok ] || { [ "$fsw" != ok ] || fsw=$fw6_status; }
fw4v=$fw4; ch4v=$chains4; fi4=$filter4; na4=$nat4; ma4=$mangle4
fw6v=$fw6; ch6v=$chains6; fi6=$filter6; na6=$nat6; ma6=$mangle6
[ "$fw4_status" = ok ] || { fw4v=unknown; ch4v=unknown; fi4=unknown; na4=unknown; ma4=unknown; }
[ "$fw6_status" = ok ] || { fw6v=unknown; ch6v=unknown; fi6=unknown; na6=unknown; ma6=unknown; }
emit firewall iptables "$fsw" ipv4_rules=$fw4v,ipv4_chains=$ch4v,ipv4_filter=$fi4,ipv4_nat=$na4,ipv4_mangle=$ma4,ipv6_rules=$fw6v,ipv6_chains=$ch6v,ipv6_filter=$fi6,ipv6_nat=$na6,ipv6_mangle=$ma6

firewall_features() {
    if [ "$2" != ok ]; then
        emit "ipv${1}_firewall_features" iptables "$2" reason=query_unavailable
        return
    fi
    summary=$(printf '%s\n' "$3" | awk '
        BEGIN { policy="unknown" }
        /^\*/ { table=substr($1, 2) }
        table=="filter" && $1==":FORWARD" {
            if ($2=="ACCEPT" || $2=="DROP") policy=tolower($2)
        }
        $1=="-A" {
            if (table=="filter" && $2=="FORWARD") forward++
            for (i=3; i<NF; i++) {
                if ($i!="-j" && $i!="--jump") continue
                target=$(i+1)
                if (table=="nat" && (target=="SNAT" || target=="MASQUERADE")) source_nat++
                if (table=="nat" && (target=="DNAT" || target=="REDIRECT")) dest_nat++
                if (table=="mangle" && (target=="MARK" || target=="CONNMARK")) mark++
                break
            }
        }
        END {
            printf "forward_policy=%s,forward_rules=%d,source_nat=%d,dest_nat=%d,mark_rules=%d", policy, forward, source_nat, dest_nat, mark
        }')
    if [ -n "$summary" ]; then emit "ipv${1}_firewall_features" iptables ok "$summary"
    else emit "ipv${1}_firewall_features" iptables failed reason=parser_failed
    fi
}
firewall_features 4 "$fw4_status" "$fw4_text"
firewall_features 6 "$fw6_status" "$fw6_text"

# Neighbor tables expose counts only.
run_capture ip -4 neigh show
n4s=$RUN_STATUS; n4text=$RUN_TEXT; n4=$(line_count "$n4text")
run_capture ip -6 neigh show
n6s=$RUN_STATUS; n6text=$RUN_TEXT; n6=$(line_count "$n6text")
ns=ok; [ "$n4s" = ok ] || ns=$n4s; [ "$n6s" = ok ] || { [ "$ns" != ok ] || ns=$n6s; }
n4v=$n4; n6v=$n6; [ "$n4s" = ok ] || n4v=unknown; [ "$n6s" = ok ] || n6v=unknown
emit neighbors ip "$ns" ipv4=$n4v,ipv6=$n6v

# Wi-Fi PHY, AP interface, and associated station counts. Interface identifiers
# are never output; station dump rows are counted without retaining addresses.
run_capture iw dev
iw_status=$RUN_STATUS; iw_text=$RUN_TEXT
phys=$(count_pattern "$iw_text" '^phy#')
ap_records=$(printf '%s\n' "$iw_text" | awk '/^phy#/ { p=$1; sub("phy#", "", p) } $1=="Interface" { i=$2 } $1=="type" && $2=="AP" { n++; if(i!="" && n<=4) names=names " " p ":" i } END { print n+0; print names }')
apn=$(printf '%s\n' "$ap_records" | awk 'NR==1 {print $0}')
apnames=$(printf '%s\n' "$ap_records" | awk 'NR==2 {print $0}')
stations=0
station_text=
station_status=$iw_status; station_scans=0
phy0=0; phy1=0; phy2=0; phy3=0; phy_other=0
for record in $apnames; do
    [ "$station_scans" -lt 4 ] || break
    phy=${record%%:*}; iface=${record#*:}
    case "$iface" in *[!A-Za-z0-9_.:-]*|'') continue;; esac
    case "$phy" in ''|*[!0-9]*) continue;; esac
    case "$iface" in [A-Za-z0-9]*) ;; *) continue;; esac
    station_scans=$((station_scans + 1))
    run_capture iw dev "$iface" station dump
    if [ "$RUN_STATUS" = ok ]; then
        one=$(count_pattern "$RUN_TEXT" '^Station '); stations=$((stations + one))
        station_text=${station_text}${station_text:+
}$RUN_TEXT
        case "$phy" in 0) phy0=$((phy0 + one));; 1) phy1=$((phy1 + one));; 2) phy2=$((phy2 + one));; 3) phy3=$((phy3 + one));; *) phy_other=$((phy_other + one));; esac
    elif [ "$station_status" = ok ]; then station_status=$RUN_STATUS; fi
done
station_value=$stations; [ "$station_status" = ok ] || station_value=unknown
phys_value=$phys; ap_value=$apn; [ "$iw_status" = ok ] || { phys_value=unknown; ap_value=unknown; }
emit wireless iw "$station_status" phys=$phys_value,ap_interfaces=$ap_value,ap_stations=$station_value,phy0_stations=$phy0,phy1_stations=$phy1,phy2_stations=$phy2,phy3_stations=$phy3,other_phy_stations=$phy_other,station_scans=$station_scans

run_capture iw list
iwcap_status=$RUN_STATUS; iwcap_text=$RUN_TEXT
cap_ap=$(count_pattern "$iwcap_text" '^[[:space:]]*[*] AP$')
cap_managed=$(count_pattern "$iwcap_text" '^[[:space:]]*[*] managed$')
cap_bands=$(count_pattern "$iwcap_text" '^[[:space:]]*Band [0-9]+:')
if [ "$iwcap_status" = ok ]; then emit wireless_capabilities iw "$iwcap_status" ap_mode=$cap_ap,managed_mode=$cap_managed,bands=$cap_bands; else emit wireless_capabilities iw "$iwcap_status" ap_mode=unknown,managed_mode=unknown,bands=unknown; fi

# Process ownership correlation uses process names only; never inspect args or
# command lines. Keep output to counts and whether the diagnostic package runs.
run_capture ps -A -o USER,NAME
ps_status=$RUN_STATUS; ps_text=$RUN_TEXT
nemesis_proc=$(count_pattern "$ps_text" 'nemesis')
tether_proc=$(count_pattern "$ps_text" 'tether|hostapd|dnsmasq')
kp_proc=$(count_pattern "$ps_text" 'korea[.]projection|korea_projection|kp[.]')
root_proc=$(count_pattern "$ps_text" '^root[[:space:]]')
procstate=absent; [ "$nemesis_proc" -gt 0 ] && procstate=present
np=$nemesis_proc; tp=$tether_proc; kp=$kp_proc; rp=$root_proc
[ "$ps_status" = ok ] || { np=unknown; tp=unknown; kp=unknown; rp=unknown; procstate=unknown; }
emit processes ps "$ps_status" nemesis=$np,tether=$tp,korea_projection=$kp,root_owned=$rp,diagnostic=$procstate

# Correlate only fixed Korea Projection runtime signals. Read no config, PID,
# boot ID, or command-line content; these are presence/coarse-state probes.
run_capture getprop sys.kp.aa_ap
kp_signal=$RUN_TEXT
backend_status=$RUN_STATUS
case "$kp_signal" in 1|true|TRUE|on|ON) kp_signal_state=on;; 0|false|FALSE|off|OFF) kp_signal_state=off;; *) kp_signal_state=unknown;; esac
presence() { if [ -e "$1" ]; then echo present; else echo absent; fi; }
kp_config=$(presence /data/misc/wifi/hostapd-kp.conf)
kp_runtime=$(presence /data/local/tmp/korea.projection)
kp_pidfile=$(presence /data/local/tmp/korea.projection/dnsmasq.pid)
emit backend_signals android "$backend_status" ap_signal=$kp_signal_state,hostapd_config=$kp_config,runtime=$kp_runtime,dnsmasq_pidfile=$kp_pidfile,processes=$kp_proc

run_capture getprop init.svc.netd
netd_status=$RUN_STATUS
case "$RUN_TEXT" in running) netd=running;; stopped) netd=stopped;; restarting) netd=restarting;; *) netd=unknown;; esac
run_capture service check connectivity
connectivity_status=$RUN_STATUS
if [ "$connectivity_status" = ok ]; then
    if [ "$(count_pattern "$RUN_TEXT" ': found$')" -gt 0 ]; then connectivity=present; else connectivity=absent; fi
else connectivity=unknown; fi
run_capture service check network_management
netmgr_status=$RUN_STATUS
if [ "$netmgr_status" = ok ]; then
    if [ "$(count_pattern "$RUN_TEXT" ': found$')" -gt 0 ]; then network_management=present; else network_management=absent; fi
else network_management=unknown; fi
svc_status=ok
for state in "$netd_status" "$connectivity_status" "$netmgr_status"; do
    if [ "$state" != ok ]; then svc_status=$state; break; fi
done
emit android_services service "$svc_status" netd=$netd,netd_status=$netd_status,connectivity=$connectivity,connectivity_status=$connectivity_status,network_management=$network_management,network_management_status=$netmgr_status
run_ndc_capture 210 tether status
tether_status=$RUN_STATUS; tether_status_text=$RUN_TEXT
if [ "$tether_status" = ok ]; then
    case "$tether_status_text" in *Tethering*started*) tether_state=started;; *Tethering*stopped*) tether_state=stopped;; *) tether_state=unknown;; esac
else tether_state=unknown; fi
case "$tether_state:$tether_status" in
    started:ok|stopped:ok) tether_available=available;;
    *:unsupported) tether_available=unsupported;;
    *) tether_available=unknown;;
esac
run_ndc_capture 111 tether interface list
tether_if_status=$RUN_STATUS; tether_if_text=$RUN_TEXT
run_ndc_capture 112 tether dns list
tether_dns_status=$RUN_STATUS; tether_dns_text=$RUN_TEXT
if [ "$tether_if_status" = ok ]; then tether_if_count=$(printf '%s\n' "$tether_if_text" | awk '$1 ~ /^(wlan|wifi|ap|rmnet|usb|eth|ccmni|pdp)[A-Za-z0-9_.:-]*$/ {n++} END {print n+0}'); else tether_if_count=unknown; fi
if [ "$tether_dns_status" = ok ]; then tether_dns_count=$(printf '%s\n' "$tether_dns_text" | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$/ || $i ~ /^[0-9A-Fa-f:]+:[0-9A-Fa-f:]+$/) n++} END {print n+0}'); else tether_dns_count=unknown; fi
emit netd_tether_feature ndc "$tether_status" availability=$tether_available,state=$tether_state,interfaces=$tether_if_count,dns_records=$tether_dns_count
emit reachability policy unsupported reason=active_probe_disabled
emit carrier_authorization policy unsupported reason=not_exposed

# Socket presence in this network namespace cannot identify the server owner
# or prove that the daemon has issued addresses. Retain counts, never addresses.
dhcp_sockets() {
    if [ -r "$1" ]; then
        count=$(awk -v port="$2" 'NR > 1 { split($2, a, ":"); if (toupper(a[2]) == port) n++ } END { print n+0 }' "$1" 2>/dev/null)
        if [ -n "$count" ]; then emit "$3" proc ok "sockets=$count"; else emit "$3" proc failed reason=query_failed; fi
    elif [ -e "$1" ]; then emit "$3" proc permission_denied reason=access_denied
    else emit "$3" proc unsupported reason=proc_unavailable
    fi
}
dhcp_sockets /proc/net/udp 0043 dhcp_ipv4_listeners
dhcp_sockets /proc/net/udp6 0223 dhcp_ipv6_listeners

# Android 4.4's pinned dnsmasq build uses this fixed lease path by default.
# Drop hardware addresses, hostnames, and client IDs before the relationship
# parser sees rows; only a numeric expiry and validated IPv4 address remain.
REL_LEASE_STATUS=ok
REL_LEASE_TEXT=
if [ -r /data/misc/dhcp/dnsmasq.leases ]; then
    REL_LEASE_TEXT=$(awk 'NF >= 5 && $1 ~ /^[0-9]+$/ && $2 ~ /^([[:xdigit:]][[:xdigit:]]:){5}[[:xdigit:]][[:xdigit:]]$/ && $3 ~ /^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$/ { split($3,a,"."); if(a[1]<256 && a[2]<256 && a[3]<256 && a[4]<256) print $1, $2, $3 }' /data/misc/dhcp/dnsmasq.leases 2>/dev/null)
elif [ -e /data/misc/dhcp/dnsmasq.leases ]; then REL_LEASE_STATUS=permission_denied
else REL_LEASE_STATUS=unsupported
fi

# Attribute daemon evidence only through fixed paths and /proc's parent/name
# fields. Never pass process arguments through to output; only numeric dnsmasq
# range/options and fixed owner tags enter the relationship parser.
REL_PROVIDERS=
rel_provider() { REL_PROVIDERS=${REL_PROVIDERS}${REL_PROVIDERS:+
}$1; }
proc_name() {
    PROC_NAME=; PROC_PPID=
    [ -r "/proc/$1/stat" ] || return 1
    read _p _n _state _ppid _rest < "/proc/$1/stat" 2>/dev/null || return 1
    case "$_n" in '(netd)'|'(dnsmasq)'|'(hostapd)') PROC_NAME=$_n;; *) return 1;; esac
    case "$_ppid" in ''|*[!0-9]*) return 1;; esac
    PROC_PPID=$_ppid
}
# Read argv only through an allowlist filter. The shell variable receives
# pseudonym-safe ownership tags and validated networking tokens, never raw
# process arguments, hostnames, credentials, or unrelated options.
proc_args() {
    PROC_ARGS=
    [ "$trv" = 1 ] || return 1
    if [ "$TIMEOUT_KIND" = busybox ]; then
        PROC_ARGS=$("$TIMEOUT_BIN" timeout 2 tr '\000' '\n' < "/proc/$1/cmdline" 2>/dev/null | awk '
            $0=="/data/misc/wifi/hostapd-kp.conf" { print "config=kp_hostapd"; next }
            $0=="-i" { need_iface=1; next }
            need_iface { if($0 ~ /^[A-Za-z0-9_.:-]+$/) print "--interface=" $0; need_iface=0; next }
            /^--interface=/ { v=substr($0,13); if(v ~ /^[A-Za-z0-9_.:-]+$/) print "--interface=" v; next }
            /^--dhcp-range=/ { v=substr($0,14); if(v ~ /^[0-9.,:a-fA-Fh-]+$/) print "--dhcp-range=" v; next }
            /^--dhcp-option=/ { v=substr($0,15); if(v ~ /^(3|6)(,[0-9.,:a-fA-F]+)?$/) print "--dhcp-option=" v; next }
        ') || return 1
    else
        PROC_ARGS=$("$TIMEOUT_BIN" 2 tr '\000' '\n' < "/proc/$1/cmdline" 2>/dev/null | awk '
            $0=="/data/misc/wifi/hostapd-kp.conf" { print "config=kp_hostapd"; next }
            $0=="-i" { need_iface=1; next }
            need_iface { if($0 ~ /^[A-Za-z0-9_.:-]+$/) print "--interface=" $0; need_iface=0; next }
            /^--interface=/ { v=substr($0,13); if(v ~ /^[A-Za-z0-9_.:-]+$/) print "--interface=" v; next }
            /^--dhcp-range=/ { v=substr($0,14); if(v ~ /^[0-9.,:a-fA-Fh-]+$/) print "--dhcp-range=" v; next }
            /^--dhcp-option=/ { v=substr($0,15); if(v ~ /^(3|6)(,[0-9.,:a-fA-F]+)?$/) print "--dhcp-option=" v; next }
        ') || return 1
    fi
    return 0
}
KP_DNS_PID=
if [ -r /data/local/tmp/korea.projection/dnsmasq.pid ] && [ -r /proc/sys/kernel/random/boot_id ]; then
    read _kp_pid _kp_boot < /data/local/tmp/korea.projection/dnsmasq.pid 2>/dev/null
    read _boot_id < /proc/sys/kernel/random/boot_id 2>/dev/null
    case "$_kp_pid" in ''|*[!0-9]*) :;; *) [ "$_kp_boot" = "$_boot_id" ] && KP_DNS_PID=$_kp_pid;; esac
fi
for _proc_dir in /proc/[0-9]*; do
    [ -d "$_proc_dir" ] || continue
    _pid=${_proc_dir##*/}
    proc_name "$_pid" || continue
    _child_name=$PROC_NAME
    _owner=; _parent_name=
    if proc_name "$PROC_PPID"; then _parent_name=$PROC_NAME; fi
    case "$_child_name" in
        '(hostapd)')
            PROC_ARGS=
            proc_args "$_pid" || :
            case "$_parent_name:$PROC_ARGS" in
                *'config=kp_hostapd'*) rel_provider owner=kp_hostapd;;
                '(netd):'*) rel_provider owner=netd_hostapd;;
                *) rel_provider owner=unknown_hostapd;;
            esac
            for _arg in $PROC_ARGS; do case "$_arg" in --interface=*) rel_provider "$_arg";; esac; done
            ;;
        '(dnsmasq)')
            if [ "$_pid" = "$KP_DNS_PID" ]; then _owner=kp_dnsmasq
            elif [ "$_parent_name" = '(netd)' ]; then _owner=netd_dnsmasq
            fi
            [ -n "$_owner" ] || _owner=unknown_dnsmasq
            rel_provider "owner=$_owner"
            proc_args "$_pid" || continue
            set -f
            for _arg in $PROC_ARGS; do
                case "$_arg" in
                    --interface=*|--dhcp-range=*|--dhcp-option=*) rel_provider "$_arg";;
                esac
            done
            set +f
            ;;
    esac
done

# A single native-input stream keeps private command output in process memory
# and lets relationships.awk correlate topology, peers, daemon evidence,
# DHCP leases/options, and Android tether state without writing raw files.
RELATION_FILE=/data/nemesis/apps/5w.bluelink.tethering/bin/relationships.awk
if [ -r "$RELATION_FILE" ]; then
    # Failed or unsupported probes are omitted. Feeding their empty capture to
    # the parser would turn an unavailable source into a false zero-row result.
    failed_inputs=0
    rel_input() {
        _id=$1; _source=$2; _status=$3; _text=$4
        if [ "$_status" = ok ]; then
            printf '@section %s\n' "$_id"
            [ -z "$_text" ] || printf '%s\n' "$_text"
        fi
    }
    RELATION_OUTPUT=$(
        {
            rel_input addresses4 ip "$a4status" "$a4text"
            rel_input addresses6 ip "$a6status" "$a6text"
            rel_input routes4 ip "$r4_status" "$r4_text"
            rel_input routes6 ip "$r6_status" "$r6_text"
            rel_input rules4 ip "$rule4_status" "$rule4_text"
            rel_input rules6 ip "$rule6_status" "$rule6_text"
            rel_input neighbors4 ip "$n4s" "$n4text"
            rel_input neighbors6 ip "$n6s" "$n6text"
            rel_input stations iw "$station_status" "$station_text"
            rel_input leases dhcp "$REL_LEASE_STATUS" "$REL_LEASE_TEXT"
            rel_input iptables4 iptables "$fw4_status" "$fw4_text"
            rel_input iptables6 iptables "$fw6_status" "$fw6_text"
            rel_input iwdev iw "$iw_status" "$iw_text"
            printf '%s\n' '@section providers'; printf '%s\n' "$REL_PROVIDERS"
            if [ "$tether_status" = ok ] || [ "$tether_if_status" = ok ] || [ "$tether_dns_status" = ok ]; then
                printf '%s\n' '@section tether'
                [ "$tether_status" != ok ] || { [ -n "$tether_state" ] && printf 'status=%s\n' "$tether_state"; }
                if [ "$tether_if_status" = ok ]; then printf '%s\n' "$tether_if_text" | awk '$1 ~ /^(wlan|wifi|ap|rmnet|usb|eth|ccmni|pdp)[A-Za-z0-9_.:-]*$/ {print "interface=" $1}'; fi
                if [ "$tether_dns_status" = ok ]; then printf '%s\n' "$tether_dns_text" | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$/ || $i ~ /^[0-9A-Fa-f:]+:[0-9A-Fa-f:]+$/) print "dns=" $i}'; fi
            else
                :
            fi
        } | awk -f "$RELATION_FILE" 2>/dev/null
    )
    parser_status=$?
    # The input emitter's diagnostics travel on stdout too; the parser output
    # is isolated separately below so no parser failure is mistaken for data.
    if [ "$parser_status" -eq 0 ]; then
        printf '%s\n' "$RELATION_OUTPUT"
        for input in addresses4:$a4status addresses6:$a6status routes4:$r4_status routes6:$r6_status rules4:$rule4_status rules6:$rule6_status neighbors4:$n4s neighbors6:$n6s stations:$station_status leases:$REL_LEASE_STATUS iptables4:$fw4_status iptables6:$fw6_status iwdev:$iw_status; do
            input_id=${input%%:*}; input_status=${input#*:}
            if [ "$input_status" != ok ]; then
                case "$input_id" in addresses*|routes*|rules*|neighbors*) input_source=ip;; iptables*) input_source=iptables;; stations|iwdev) input_source=iw;; leases) input_source=dhcp;; esac
                emit "relationship_input_$input_id" "$input_source" "$input_status" reason=query_unavailable
            fi
        done
        if [ "$tether_status" != ok ] && [ "$tether_if_status" != ok ] && [ "$tether_dns_status" != ok ]; then
            emit relationship_input_tether ip "$tether_status" reason=query_unavailable
        fi
        emit topology_relations collector ok parser=complete
    else
        emit topology_relations collector failed reason=parser_failed
        [ "$REL_LEASE_STATUS" = ok ] || emit dhcp_leases proc "$REL_LEASE_STATUS" reason=lease_file_unavailable
    fi
    [ "$REL_LEASE_STATUS" = ok ] || emit dhcp_leases proc "$REL_LEASE_STATUS" reason=lease_file_unavailable
else
    emit topology_relations collector unsupported reason=parser_unavailable
    emit dhcp_leases proc "$REL_LEASE_STATUS" reason=lease_file_unavailable
fi

read_kernel_setting() {
    read_forward "$1" "${3-}"
    emit "$2" proc "$value_status" "value=$value"
}
read_kernel_setting /proc/sys/net/ipv4/conf/all/rp_filter reverse_path_filter allow_loose
read_kernel_setting /proc/sys/net/ipv4/conf/all/route_localnet route_localnet
[ -r /proc/config.gz ] && config_visibility=present || config_visibility=unavailable
[ -d /sys/module/nf_conntrack ] && conntrack_visibility=present || conntrack_visibility=unknown
emit kernel_features proc_sysfs ok config_visibility=$config_visibility,conntrack_module=$conntrack_visibility

# Query only fixed package identifiers and emit a dotted numeric version when
# the package manager exposes one. Never emit package paths or full metadata.
package_version() {
    run_capture dumpsys package "$1"
    if [ "$RUN_STATUS" != ok ]; then PKG_STATUS=$RUN_STATUS; PKG_VERSION=unknown; return; fi
    PKG_VERSION=$(printf '%s\n' "$RUN_TEXT" | awk -F= '/versionName=/ { v=$2; if(v ~ /^[0-9]+([.][0-9]+)*$/) {print v; exit} }')
    if [ -n "$PKG_VERSION" ]; then PKG_STATUS=ok; else PKG_STATUS=unsupported; PKG_VERSION=unknown; fi
}
package_version com.nemesis.bluelinktethering
appver=$PKG_VERSION; appstatus=$PKG_STATUS
package_version korea.projection.app
kpver=$PKG_VERSION; kpstatus=$PKG_STATUS
package_version com.korea.projection
kpaltver=$PKG_VERSION; kpaltstatus=$PKG_STATUS
package_version com.hmgapi
hmgver=$PKG_VERSION; hmgstatus=$PKG_STATUS
installed_version_file() {
    if [ -r "$1" ]; then
        version=$(awk -F= '/^package-version=/ { if ($2 ~ /^[0-9]+[.][0-9]+[.][0-9]+$/) print $2; exit }' "$1" 2>/dev/null)
        if [ -n "$version" ]; then emit "$2" nemesis_metadata ok "version=$version"; else emit "$2" nemesis_metadata failed reason=unrecognized_version; fi
    elif [ -e "$1" ]; then emit "$2" nemesis_metadata permission_denied reason=access_denied
    else emit "$2" nemesis_metadata unsupported reason=metadata_unavailable
    fi
}
# Versions are fixed numeric strings or `unknown`, so safely fit the summary grammar.
emit packages pm "$appstatus" app=$appver,korea_projection_app=$kpver,korea_projection_status=$kpstatus,korea_projection_alt=$kpaltver,korea_projection_alt_status=$kpaltstatus,hmgapi_android=$hmgver,hmgapi_android_status=$hmgstatus
installed_version_file /data/nemesis/apps/korea.projection/NEMESIS.data korea_projection_version
installed_version_file /data/nemesis/apps/hmgapi/NEMESIS.data hmg_api_version
run_capture nemesis version
if [ "$RUN_STATUS" = ok ]; then
    version=$(printf '%s\n' "$RUN_TEXT" | awk '/^[0-9]+[.][0-9]+[.][0-9]+$/ { print; exit }')
    if [ -n "$version" ]; then emit nemesis_version nemesis ok "version=$version"; else emit nemesis_version nemesis failed reason=unrecognized_version; fi
else emit nemesis_version nemesis "$RUN_STATUS" reason=query_unavailable
fi

# This is the installed mod manifest, not the settings file or the Release ZIP.
# Select just the canonical version line used by the pinned upstream manifest.
mod_manifest=/data/hmgapi/mods/wireless-carplay-aa/mod.json
if [ -r "$mod_manifest" ]; then
    version=$(awk '/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"[0-9]+[.][0-9]+[.][0-9]+"[[:space:]]*,?[[:space:]]*$/ { split($0, parts, "\""); print parts[4]; exit }' "$mod_manifest" 2>/dev/null)
    if [ -n "$version" ]; then emit wireless_mod_version hmg_api_metadata ok "version=$version"; else emit wireless_mod_version hmg_api_metadata failed reason=unrecognized_version; fi
elif [ -e "$mod_manifest" ]; then emit wireless_mod_version hmg_api_metadata permission_denied reason=access_denied
else emit wireless_mod_version hmg_api_metadata unsupported reason=metadata_unavailable
fi

end_record
exit 0
