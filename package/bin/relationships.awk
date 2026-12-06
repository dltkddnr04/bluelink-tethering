# Read-only, relation-preserving parser for fixed, already-captured network
# sections. Input is `@section NAME` followed by native tool lines. Only
# aliases, enums, booleans, and bounded counts are emitted; raw values never are.
# Compatible with POSIX awk / BusyBox awk (no bitwise extensions).
BEGIN {
    max_rows = 500
    max_global_rows = 1000
    section = ""
    total = global_rows = 0
    ip_count = mac_count = iface_count = net_count = chain_count = 0
    addr_count = route_count = rule_count = neigh_count = station_count = lease_count = 0
    fw_count = fw_chain_global = iwdev_count = config_count = 0
    ipv4_routes = ipv6_routes = ipv4_rules = ipv6_rules = 0
}
function emit(id, source, summary) {
    printf "{\"id\":\"%s\",\"source\":\"%s\",\"status\":\"ok\",\"summary\":\"%s\"}\n", id, source, summary
}
function clean(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
function num(s) { return s ~ /^[0-9]+$/ }
function normnum(s) { sub(/^0+/, "", s); return s == "" ? "0" : s }
function role(s) {
    if (s == "") return "unknown"
    if (s ~ /^(wlan|wifi)/) return "wifi"
    if (s ~ /^(rmnet|ccmni|pdp)/) return "cellular"
    if (s ~ /^(eth|usb)/) return "ethernet"
    if (s ~ /^(lo|dummy|sit|tun|tap|br)/) return "virtual"
    if (s ~ /^[[:alnum:]_.-]+$/) return "other"
    return "unknown"
}
function canonical_ip(s, family, slash, p, v) {
    slash=index(s,"/"); if(slash) { p=substr(s,slash+1); s=substr(s,1,slash-1) }
    if(s ~ /^[0-9.]+$/) { v=ip4num(s); if(v<0)return ""; return ip4text(v) }
    v=expand6(s); if(v=="")return ""; return v
}
function alias_ip(s, c) { c=canonical_ip(s); if(c=="")return "unknown"; if (!(c in ip_alias)) { ip_alias[c] = "ip" ++ip_count; ip_order[ip_count] = c } return ip_alias[c] }
function canonical_mac(s, a,n,i) {
    s=tolower(s); gsub(/-/,":",s)
    if(s !~ /^[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]$/) return ""
    return s
}
function alias_mac(s, c) { c=canonical_mac(s); if(c=="")return "none"; if (!(c in mac_alias)) { mac_alias[c] = "mac" ++mac_count; mac_order[mac_count] = c } return mac_alias[c] }
function alias_if(s) { if (!(s in iface_alias)) { iface_alias[s] = "iface" ++iface_count; iface_order[iface_count] = s; iface_role[s] = role(s) } return iface_alias[s] }
function alias_chain(s) { if (!(s in chain_alias)) { chain_alias[s] = "chain" ++chain_count; chain_order[chain_count] = s } return chain_alias[s] }
function ip4num(s, a,n,i,v) {
    if (s !~ /^[0-9.]+$/) return -1
    n=split(s,a,"\\."); if(n!=4) return -1; v=0
    for(i=1;i<=4;i++) { if(!num(a[i]) || length(a[i])>3 || a[i]+0>255) return -1; v=v*256+(a[i]+0) }
    return v
}
function ip4text(v) { return int(v/16777216) "." int(v/65536)%256 "." int(v/256)%256 "." v%256 }
function net4(ip,plen, v, block) {
    v=ip4num(ip); if(v<0 || !num(plen) || plen+0>32) return ""
    block=2^(32-(plen+0)); return ip4text(int(v/block)*block) "/" (plen+0)
}
function expand6(s, a,n, p,q, left,right, i,j, out, h6n, missing, h6,b,h6r,val) {
    s=tolower(s); if(s !~ /^[0-9a-f:]+$/ || index(s,":")==0) return ""
    if (index(s,"::")) {
        q=0; h6n=0; split(s,p,"::"); left=p[1]; right=p[2]; n=0
        if(left!="") { n=split(left,a,":"); for(i=1;i<=n;i++) h6[++h6n]=a[i] }
        h6n=n
        if(right!="") { q=split(right,b,":"); for(i=1;i<=q;i++) h6r[i]=b[i] }
        missing=8-h6n-(right==""?0:q); if(missing<1) return ""
        out=""; for(i=1;i<=h6n;i++) { val=strtonum_safe(h6[i]); if(val<0)return ""; out=out sprintf("%04x",val) ":" }
        for(i=1;i<=missing;i++) out=out "0000:"
        for(i=1;i<=q;i++) { val=strtonum_safe(h6r[i]); if(val<0)return ""; out=out sprintf("%04x",val) ":" }
    } else {
        n=split(s,a,":"); if(n!=8) return ""; out=""
        for(i=1;i<=8;i++) { val=strtonum_safe(a[i]); if(val<0)return ""; out=out sprintf("%04x",val) ":" }
    }
    sub(/:$/,"",out); return out
}
function strtonum_safe(s, i,v,c) {
    if(s=="") return 0; if(length(s)>4 || s !~ /^[0-9a-f]+$/) return -1
    v=0; for(i=1;i<=length(s);i++){ c=index("0123456789abcdef",substr(s,i,1))-1; if(c<0)return -1; v=v*16+c } return v
}
function net6(ip,plen, full, blocks, rem, val, mask, i, out) {
    if(!num(plen) || plen+0>128) return ""
    full=expand6(ip); if(full=="") return ""
    split(full,blocks,":"); rem=plen+0; out=""
    for(i=1;i<=8;i++) {
        val=strtonum_safe(blocks[i]); if(val<0)return ""
        if(rem>=16) rem-=16
        else if(rem>0) { mask=2^(16-rem); val=int(val/mask)*mask; rem=0 }
        else val=0
        out=out sprintf("%04x",val) (i<8?":":"")
    }
    return out "/" (plen+0)
}
function alias_net(s) { if (!(s in net_alias)) { net_alias[s]="net" ++net_count; net_order[net_count]=s } return net_alias[s] }
function splitline(line, a) { line=clean(line); return split(line,a,/[[:space:]]+/) }
function firewall_line(line, i,ch,quoted,escaped,output) {
    for(i=1;i<=length(line);i++) {
        ch=substr(line,i,1)
        if(quoted) {
            if(escaped) escaped=0
            else if(ch=="\\") escaped=1
            else if(ch=="\"") quoted=0
        } else if(ch=="\"") {
            quoted=1; output=output "opaque"
        } else output=output ch
    }
    return output
}
function mark_value(value) {
    if(value ~ /^0[xX][0-9a-fA-F]+$/ && length(value)<=10) return tolower(value)
    if(value ~ /^[0-9]+$/ && length(value)<=10 && value+0<=4294967295) return normnum(value)
    return "unknown"
}
function port_value(value, parts, count) {
    if(value=="") return "none"
    count=split(value,parts,":")
    if(count==1 && num(parts[1]) && parts[1]+0<=65535) return normnum(parts[1])
    if(count==2 && num(parts[1]) && num(parts[2]) && parts[1]+0<=parts[2]+0 && parts[2]+0<=65535)
        return normnum(parts[1]) "-" normnum(parts[2])
    return "unknown"
}
function field(a,n,key, i) { for(i=1;i<n;i++) if(a[i]==key) return a[i+1]; return "" }
function relation_member(ip, family, i, net, best, bestplen) {
    best="none"; bestplen=-1
    if(family=="4") {
        for(i=1;i<=addr_count;i++) if(addr_family[i]==4) { net=net4(ip,addr_prefix[i]); if(net!="" && net==addr_net[i] && addr_prefix[i]+0>bestplen) { best=addr_net_alias[i]; bestplen=addr_prefix[i]+0 } }
    } else {
        for(i=1;i<=addr_count;i++) if(addr_family[i]==6) { net=net6(ip,addr_prefix[i]); if(net!="" && net==addr_net[i] && addr_prefix[i]+0>bestplen) { best=addr_net_alias[i]; bestplen=addr_prefix[i]+0 } }
    }
    return best
}
function emit_detail(id,src,summary) {
    total++
    if(total<=max_rows && global_rows<max_global_rows) { emit(id,src,summary); global_rows++ }
}
function reset_rows() { total=0 }
function was_truncated() { return (total>max_rows || global_rows>=max_global_rows) ? 1 : 0 }
function finish_section( s,src,summary,cut) {
    if(section=="") return
    src=(section ~ /^stations$|^iwdev$/ ? "iw" : (section=="providers" ? "proc" : (section=="tether" ? "ndc" : (section=="leases" || section=="dhcpconfig" ? "dhcp" : (section ~ /^iptables/ ? "iptables" : "ip")))))
    if(section ~ /^addresses/) emit("rel_" section "_summary",src,"entries=" addr_section_count ",truncated=" was_truncated())
    else if(section ~ /^routes/) emit("rel_" section "_summary",src,"entries=" route_section_count ",truncated=" was_truncated())
    else if(section ~ /^rules/) emit("rel_" section "_summary",src,"entries=" rule_section_count ",truncated=" was_truncated())
    else if(section ~ /^neighbors/) emit("rel_" section "_summary",src,"entries=" neigh_section_count ",truncated=" was_truncated())
    else if(section=="stations") emit("rel_stations_summary",src,"entries=" station_section_count ",truncated=" was_truncated())
    else if(section=="leases") emit("rel_leases_summary",src,"entries=" lease_section_count ",truncated=" was_truncated())
    else if(section ~ /^iptables/) emit("rel_" section "_summary",src,"rules=" fw_section_count ",chains=" fw_chain_count ",truncated=" was_truncated())
    else if(section=="iwdev") emit("rel_iwdev_summary",src,"interfaces=" iwdev_section_count ",truncated=" was_truncated())
    else if(section=="dhcpconfig" || section=="providers") emit("rel_" section "_summary",src,"options=" config_section_count ",truncated=" was_truncated())
    else if(section=="tether") emit("rel_tether_summary",src,"records=" tether_section_count ",truncated=" was_truncated())
}
function start_section(s) {
    finish_section(); section=s; addr_section_count=route_section_count=rule_section_count=neigh_section_count=0
    station_section_count=lease_section_count=fw_section_count=fw_chain_count=iwdev_section_count=config_section_count=0
    reset_rows()
}
function parse_address(a,n, family, ifidx, dev, cidr, slash, ip, plen, net, na, id) {
    family=(section ~ /6$/?6:4); ifidx=""; dev=""; cidr=""
    if(a[1] ~ /^[0-9]+:$/) ifidx=normnum(substr(a[1],1,length(a[1])-1))
    dev=a[2]; for(i=1;i<=n;i++) if(a[i]==(family==4?"inet":"inet6") && i<n) cidr=a[i+1]
    slash=index(cidr,"/"); if(!slash) return
    ip=substr(cidr,1,slash-1); plen=substr(cidr,slash+1); if(!num(plen) || (plen+0)>(family==4?32:128)) return
    if(family==4) { if(ip4num(ip)<0)return; net=net4(ip,plen) } else { if(expand6(ip)=="")return; net=net6(ip,plen) }
    if(net=="") return
    addr_section_count++; addr_count++; dev_alias=alias_if(dev); ip_a=alias_ip(ip); net_a=alias_net(net)
    addr_family[addr_count]=family; addr_ip[addr_count]=ip; addr_prefix[addr_count]=plen; addr_net[addr_count]=net; addr_net_alias[addr_count]=net_a; addr_if[addr_count]=dev
    id="ipv" family "_address_" addr_section_count
    emit_detail("rel_" id,"ip","iface=" dev_alias ",role=" role(dev) ",ip_ref=" ip_a ",network=" net_a ",prefix=" (plen+0) ",ifindex=" (ifidx==""?"unknown":ifidx))
}
function parse_route(a,n, family,dst,via,dev,table,metric,plen,net,net_a,ip_a,if_a,seq,typ) {
    family=(section ~ /6$/?6:4); seq=++route_section_count; typ="unicast"; if(a[1] ~ /^(local|broadcast|multicast|throw|unreachable|prohibit|blackhole|unicast)$/){typ=a[1];start=2}else start=1
    dst=a[start]; if(dst=="")return
    via=field(a,n,"via"); dev=field(a,n,"dev"); table=field(a,n,"table"); metric=field(a,n,"metric")
    if(table=="")table="254"; else if(table=="main")table="254"; else if(table=="local")table="255"; else if(table=="default")table="253"; else if(!num(table))table="unknown"; else table=normnum(table)
    if(metric=="")metric="none"; else if(!num(metric))metric="unknown"; else metric=normnum(metric)
    if(dst=="default") { net_a="default"; plen="0" }
    else { slash=index(dst,"/"); if(slash){ip=substr(dst,1,slash-1);plen=substr(dst,slash+1)}else{ip=dst;plen=(family==4?32:128)}; net=(family==4?net4(ip,plen):net6(ip,plen)); if(net=="") {net_a="unknown";plen="unknown"} else net_a=alias_net(net) }
    via_a=(via==""?"none":alias_ip(via)); if_a=(dev==""?"none":alias_if(dev))
    summary="seq=" seq ",type=" typ ",network=" net_a ",prefix=" plen ",via=" via_a ",iface=" if_a ",table=" table ",metric=" metric
    emit_detail("rel_ipv" family "_route_" seq,"ip",summary)
}
function parse_rule(a,n,family,seq,table,mark,mask,from,to,iif,oif,action) {
    family=(section ~ /6$/?6:4); seq=++rule_section_count; table=field(a,n,"lookup"); if(table=="")table=field(a,n,"table"); if(table=="")table="unknown"; else if(table=="main")table="254"; else if(table=="local")table="255"; else if(!num(table))table="unknown"; else table=normnum(table)
    mark=field(a,n,"fwmark"); mask="unknown"; if(mark=="")mark="none"; else {i=index(mark,"/");if(i){mask=substr(mark,i+1);mark=substr(mark,1,i-1)};if(mark !~ /^0[xX][0-9a-fA-F]+$/ && !num(mark))mark="unknown";else mark=tolower(mark);if(mask!="unknown" && mask !~ /^(0[xX])?[0-9a-fA-F]+$/)mask="unknown"}
    from=field(a,n,"from");to=field(a,n,"to");iif=field(a,n,"iif");oif=field(a,n,"oif"); action="lookup"
    if(from=="")from="none"; else from="present"; if(to=="")to="none";else to="present"
    emit_detail("rel_ipv" family "_rule_" seq,"ip","seq=" seq ",priority=" ((a[1] ~ /^[0-9]+:$/)?normnum(substr(a[1],1,length(a[1])-1)):"unknown") ",table=" table ",mark=" mark ",mask=" mask ",from=" from ",to=" to ",iif=" (iif==""?"none":alias_if(iif)) ",oif=" (oif==""?"none":alias_if(oif)) ",action=" action)
}
function parse_neighbor(a,n,family,ip,dev,mac,state,ip_a,mac_a,if_a,net_a,seq) {
    family=(section ~ /6$/?6:4); seq=++neigh_section_count; ip=a[1]; dev=field(a,n,"dev"); mac=field(a,n,"lladdr"); state=a[n]
    if(ip=="" || (family==4?ip4num(ip)<0:expand6(ip)=="")) return
    ip_a=alias_ip(ip); if_a=(dev==""?"none":alias_if(dev)); mac_a=(mac==""?"none":alias_mac(mac)); net_a=relation_member(ip,family)
    if(state !~ /^(REACHABLE|STALE|DELAY|PROBE|FAILED|INCOMPLETE|PERMANENT|NOARP)$/)state="unknown";else state=tolower(state)
    emit_detail("rel_ipv" family "_neighbor_" seq,"ip","seq=" seq ",ip_ref=" ip_a ",iface=" if_a ",mac_ref=" mac_a ",network=" net_a ",state=" state)
}
function finish_station() { if(station_mac=="")return; seq=++station_section_count; mac_a=alias_mac(station_mac);if_a=(station_dev==""?"none":alias_if(station_dev)); emit_detail("rel_station_" seq,"iw","seq=" seq ",mac_ref=" mac_a ",iface=" if_a ",tx=" (station_tx==""?"unknown":"observed")); station_mac="";station_dev="";station_tx="" }
function parse_lease(a,n, seq,mac,ip,mac_a,ip_a,family,net_a,expstate) {
    seq=++lease_section_count; if(n<3)return
    # dnsmasq lease format: expiry, MAC, IPv4, hostname, client id.
    expstate=(a[1] ~ /^[0-9]+$/?"present":"unknown"); mac=a[2];ip=a[3]
    if(mac !~ /^[0-9a-fA-F:.-]+$/ || (ip4num(ip)<0 && expand6(ip)==""))return
    mac_a=alias_mac(mac);ip_a=alias_ip(ip);family=(index(ip,":")?6:4);net_a=relation_member(ip,family)
    emit_detail("rel_lease_" seq,"dhcp","seq=" seq ",mac_ref=" mac_a ",ip_ref=" ip_a ",network=" net_a ",expiry=" expstate)
}
function parse_iptables(a,n, seq,chain,target,action,proto, has_src,has_dst,mark,mask, srcnet,dstnet, aliasc,aliast,tablekey,targetkey,comment,iface_in,iface_out,sport,dport,neg_src,neg_dst,neg_in,neg_out,neg_sport,neg_dport,hook,transfer) {
    if(a[1] ~ /^\*/) { firewall_table=substr(a[1],2); return }
    if(a[1] ~ /^:/) {
        chain=substr(a[1],2); tablekey=(section ~ /6$/?"6":"4") ":" firewall_table ":" chain
        aliasc=alias_chain(tablekey); fw_chain_count++; fw_chain_global++; action=tolower(a[2]); if(action!="accept"&&action!="drop"&&action!="reject")action="policy"
        if(firewall_table !~ /^(filter|nat|mangle|raw|security)$/) firewall_table="unknown"
        hook=(chain ~ /^(INPUT|OUTPUT|FORWARD|PREROUTING|POSTROUTING)$/ && a[2]!="-")?tolower(chain):"none"
        emit_detail("rel_fw_chain_" fw_chain_global,"iptables","family=" (section ~ /6$/?6:4) ",table=" firewall_table ",chain=" aliasc ",policy=" action ",hook=" hook); return
    }
    if(a[1]!="-A" || n<3)return
    chain=a[2]; tablekey=(section ~ /6$/?"6":"4") ":" firewall_table ":" chain; aliasc=alias_chain(tablekey);target=field(a,n,"-j");if(target=="")target=field(a,n,"--jump"); action="unknown"
    transfer=(target==""?"none":"jump")
    if(target=="") { target=field(a,n,"-g"); if(target=="")target=field(a,n,"--goto"); if(target!="")transfer="goto" }
    if(target ~ /^(ACCEPT|DROP|REJECT|RETURN|LOG|MASQUERADE|SNAT|DNAT|MARK|CONNMARK|NOTRACK)$/)action=tolower(target)
    else if(target!="") { action="chain"; targetkey=(section ~ /6$/?"6":"4") ":" firewall_table ":" target; if(!(targetkey in chain_alias))alias_chain(targetkey) }
    proto=field(a,n,"-p"); if(proto=="")proto="any"; else if(proto !~ /^(tcp|udp|icmp|icmpv6|all|esp|ah|sctp)$/)proto="unknown";else proto=tolower(proto)
    mark=field(a,n,"--mark");mask="unknown";if(mark=="")mark=field(a,n,"--set-mark");if(mark=="")mark=field(a,n,"--set-xmark");if(mark=="")mark="none";else{idx=index(mark,"/");if(idx){mask=mark_value(substr(mark,idx+1));mark=substr(mark,1,idx-1)};mark=mark_value(mark)}
    iface_in=field(a,n,"-i"); iface_out=field(a,n,"-o"); sport=field(a,n,"--sport"); if(sport=="")sport=field(a,n,"--source-port"); dport=field(a,n,"--dport"); if(dport=="")dport=field(a,n,"--destination-port")
    neg_src=neg_dst=neg_in=neg_out=neg_sport=neg_dport=0
    for(i=1;i<=n;i++) if(a[i]=="!") { if(i<n && (a[i+1]=="-s"||a[i+1]=="--source"))neg_src=1; if(i<n && (a[i+1]=="-d"||a[i+1]=="--destination"))neg_dst=1; if(i<n && a[i+1]=="-i")neg_in=1; if(i<n && a[i+1]=="-o")neg_out=1; if(i<n && (a[i+1]=="--sport"||a[i+1]=="--source-port"))neg_sport=1; if(i<n && (a[i+1]=="--dport"||a[i+1]=="--destination-port"))neg_dport=1 }
    srcnet="none";dstnet="none";s=field(a,n,"-s");if(s=="")s=field(a,n,"--source");d=field(a,n,"-d");if(d=="")d=field(a,n,"--destination")
    if(s!="") { split(s,z,"/"); p=(length(z)>1?z[2]:(section ~ /6$/?128:32)); nx=(section ~ /6$/?net6(z[1],p):net4(z[1],p)); srcnet=(nx==""?"unknown":alias_net(nx)) }
    if(d!="") { split(d,z,"/"); p=(length(z)>1?z[2]:(section ~ /6$/?128:32)); nx=(section ~ /6$/?net6(z[1],p):net4(z[1],p)); dstnet=(nx==""?"unknown":alias_net(nx)) }
    seq=++fw_section_count; fw_count++; aliast=(action=="chain"?chain_alias[targetkey]:action)
    comment=0; for(i=1;i<=n;i++) if(a[i]=="--comment") comment=1
    if(firewall_table !~ /^(filter|nat|mangle|raw|security)$/) firewall_table="unknown"
    emit_detail("rel_fw_rule_" fw_count,"iptables","family=" (section ~ /6$/?6:4) ",table=" firewall_table ",seq=" seq ",chain=" aliasc ",target=" aliast ",action=" action ",transfer=" transfer ",proto=" proto ",in_iface=" (iface_in==""?"none":alias_if(iface_in)) ",out_iface=" (iface_out==""?"none":alias_if(iface_out)) ",source=" srcnet ",source_negated=" neg_src ",destination=" dstnet ",destination_negated=" neg_dst ",sport=" port_value(sport) ",sport_negated=" neg_sport ",dport=" port_value(dport) ",dport_negated=" neg_dport ",mark=" mark ",mask=" mask ",comment=" comment)
}
function parse_iwdev(a,n, dev,typ,seq,dev_a,role_a) {
    if(a[1] ~ /^phy#[0-9]+$/) { iw_phy=substr(a[1],5); return }
    if(a[1]=="Interface" && n>=2) { dev=a[2]; dev_a=alias_if(dev); typ="unknown"; iwdev_section_count++; emit_detail("iw_interface_" iwdev_section_count,"iw","seq=" iwdev_section_count ",iface=" dev_a ",role=" role(dev) ",phy=" (iw_phy==""?"unknown":"phy" normnum(iw_phy))); iwdev_iface=dev; return }
    if(a[1]=="type" && n>=2 && iwdev_iface!="") { t=a[2]; if(t !~ /^(managed|AP|monitor|P2P-client|P2P-GO|mesh|IBSS)$/)t="unknown";else t=tolower(t); emit("rel_iw_interface_type_" iwdev_section_count,"iw","iface=" alias_if(iwdev_iface) ",type=" t) }
}
function parse_dhcpconfig(a,n, key, val, category) {
    # Only fixed canonical options and coarse values are retained.
    for(i=1;i<=n;i++) if(a[i] ~ /(^|--)dhcp-/) { key=a[i]; category="other"; if(key ~ /dhcp-range/)category="range";else if(key ~ /dhcp-option/)category="option";else if(key ~ /dhcp-host/)category="host";else if(key ~ /dhcp-authoritative/)category="authoritative";else if(key ~ /dhcp-leasefile/)category="leasefile"; config_section_count++; emit_detail("rel_dhcp_config_" config_section_count,"dhcp","seq=" config_section_count ",option=" category) }
}
function mask_prefix(mask, a,n,i,oct,bits,seen_zero) {
    if(mask !~ /^[0-9.]+$/ || split(mask,a,"\\.")!=4)return ""
    bits=0; seen_zero=0
    for(i=1;i<=4;i++) { if(!num(a[i]) || a[i]+0>255)return ""; oct=a[i]+0
        while(oct>0) { if(seen_zero)return ""; bits++; oct=int(oct/2) }
        if(a[i]+0!=255 && a[i]+0!=0) { # only contiguous byte masks are accepted
            if(a[i]+0!=254 && a[i]+0!=252 && a[i]+0!=248 && a[i]+0!=240 && a[i]+0!=224 && a[i]+0!=192 && a[i]+0!=128)return ""
            seen_zero=1
        } else if(a[i]+0==0)seen_zero=1
    }
    return bits
}
function parse_provider(a,n, key,owner,value,parts,count,start,end,mask,prefix,network,netref,opt,kind,ips,ipcount,j,ip,refs,code,provider) {
    for(i=1;i<=n;i++) {
        key=a[i]
        if(key ~ /^(owner|config)=/) { owner=substr(key,index(key,"=")+1); if(owner !~ /^(kp_hostapd|netd_hostapd|foreign_hostapd|unknown_hostapd|kp_dnsmasq|netd_dnsmasq|unknown_dnsmasq)$/) owner="unknown"; config_section_count++; current_provider="provider" ++provider_count; emit_detail("rel_provider_" config_section_count,"proc","seq=" config_section_count ",provider=" current_provider ",owner=" owner) }
        else if(key ~ /^--interface=/) { value=substr(key,13); if(value !~ /^[[:alnum:]_.-]+$/) value=""; if(value!="") { config_section_count++; provider=(current_provider==""?"unknown":current_provider); emit_detail("rel_provider_" config_section_count,"proc","seq=" config_section_count ",provider=" provider ",iface=" alias_if(value) ",role=" role(value)) } }
        else if(key ~ /^--dhcp-range=/) {
            value=substr(key,14); count=split(value,parts,","); start=parts[1];end=(count>1?parts[2]:"");mask=(count>2?parts[3]:"")
            if(ip4num(start)<0 || (end!="" && ip4num(end)<0)) { start="";end="" }
            refs="none"; network="none"
            if(start!="") { refs=alias_ip(start); if(end!="") refs=refs ":" alias_ip(end) }
            prefix=mask_prefix(mask); if(prefix!="" && start!="") { network=alias_net(net4(start,prefix)) }
            config_section_count++; provider=(current_provider==""?"unknown":current_provider)
            emit_detail("rel_provider_" config_section_count,"proc","seq=" config_section_count ",provider=" provider ",option=range,range_start_ref=" (start==""?"none":alias_ip(start)) ",range_end_ref=" (end==""?"none":alias_ip(end)) ",network=" network ",prefix=" (prefix==""?"unknown":prefix))
        }
        else if(key ~ /^--dhcp-option=/) {
            value=substr(key,15); count=split(value,parts,","); code=parts[1]; kind=(code=="3"?"router":(code=="6"?"dns":"other")); refs="none"; ipcount=0
            valid=1
            if((code=="3"||code=="6") && count>1) { refs=""; for(j=2;j<=count;j++) { ip=parts[j]; if(ip4num(ip)>=0 || expand6(ip)!="") { ipcount++; refs=refs (refs==""?"_":"_") alias_ip(ip) } else valid=0 }; if(refs=="")refs="none" }
            config_section_count++; provider=(current_provider==""?"unknown":current_provider)
            state=(ipcount?"configured":"suppressed"); if(count>1 && !valid) { state="unknown"; refs="none" }
            emit_detail("rel_provider_" config_section_count,"proc","seq=" config_section_count ",provider=" provider ",option=" kind ",state=" state ",option_refs=" refs)
        }
    }
}
function parse_tether(a,n,key,value,ip_a,family) {
    key=a[1]; value=a[2]; if(index(key,"=")>0) { split(key,b,"="); key=b[1]; value=b[2] }
    if(key=="status") { if(value!="started"&&value!="stopped")value="unknown"; tether_section_count++; emit_detail("rel_tether_" tether_section_count,"ndc","seq=" tether_section_count ",status=" value) }
    else if(key=="interface") { if(value=="")return; tether_section_count++; emit_detail("rel_tether_" tether_section_count,"ndc","seq=" tether_section_count ",iface=" alias_if(value) ",role=" role(value)) }
    else if(key=="dns") { family=(index(value,":")?6:4); if(family==4 && ip4num(value)<0)return; if(family==6 && expand6(value)=="")return; ip_a=alias_ip(value); tether_section_count++; emit_detail("rel_tether_" tether_section_count,"ndc","seq=" tether_section_count ",dns_ref=" ip_a ",family=" family) }
}
{
    line=$0
    if(line ~ /^@section[[:space:]]/) { finish_station(); n=splitline(line,h); start_section(h[2]); next }
    if(section=="")next
    if(section ~ /^iptables/) line=firewall_line(line)
    n=splitline(line,a); if(n==0)next
    if(section ~ /^addresses/) parse_address(a,n)
    else if(section ~ /^routes/) parse_route(a,n)
    else if(section ~ /^rules/) parse_rule(a,n)
    else if(section ~ /^neighbors/) parse_neighbor(a,n)
    else if(section=="stations") {
        if(a[1]=="Station") { finish_station(); station_mac=a[2]; for(i=1;i<=n;i++)if((a[i]=="on" || a[i]=="(on") && i<n){station_dev=a[i+1];sub(/^\(/,"",station_dev);sub(/\)$/,"",station_dev)} }
        else if(a[1]=="tx" && a[2]=="bytes:")station_tx="observed"
    }
    else if(section=="leases") parse_lease(a,n)
    else if(section ~ /^iptables/) parse_iptables(a,n)
    else if(section=="iwdev")parse_iwdev(a,n)
    else if(section=="dhcpconfig")parse_dhcpconfig(a,n)
    else if(section=="providers")parse_provider(a,n)
    else if(section=="tether")parse_tether(a,n)
}
END { finish_station(); finish_section() }
