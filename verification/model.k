import std;
import rpc_websocket from "..";
import net;

fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() {
    for i in 256 { let n = i % 16; var f: u8[17] = [97; 17]; f[0] = 130; f[1] = n as u8;
        var out: u8[>..] = []; let count = rpc_websocket::read_message(f, i >= 128, i / 16 % 8, out);
        law(i, i < 128 && n <= i / 16, count >= 0, if count >= 0 { out.len == n && count == n + 2 } else { out.len == 0 }); }
    var index = 256;
    for prior in 4 { for op in 16 { for bits in 8 { for size in 2 {
        frame_law(index, prior, op, bits, size); index += 1;
    } } } }
    for flags in 128 { http_law(index, flags); index += 1; }
    for issue in 12 { for mask in 2 { for stop in 2 {
        bad_law(index, issue, mask, stop); index += 1;
    } } }
    remotedialer_cases(index);
}
// Independent frame table. Previously fragmented data contains one byte.
fn frame_law(index: i64, prior: i64, op: i64, bits: i64, size: i64) {
    var r = rpc_websocket::Receiver { .. }; var out = str("keep");
    if prior == 1 || prior == 2 {
        let first = if prior == 1 { "\x01\x01x" } else { "\x02\x01x" };
        let consumed, event = rpc_websocket::consume(r, first, false, 2, out);
        assert(consumed == 3 && event == 0);
    }
    if prior == 3 { rpc_websocket::cancel(r); }
    let fin = (bits & 1) != 0; let masked = (bits & 2) != 0; let reserved = (bits & 4) != 0;
    var f = str(""); f.push((op + 128 * (bits & 1) + 16 * (bits / 4)) as u8);
    f.push((128 * ((bits / 2) % 2) + size + 1) as u8);
    if size == 0 { f.push(97); } else { f.append("\x03\xe8"); }
    let n, event = rpc_websocket::consume(r, f, false, 2, out);
    let initial = prior == 0 && (op == 1 || op == 2);
    let resume = (prior == 1 || prior == 2) && op == 0 && size == 0;
    let control = fin && (op == 9 || op == 10 || (op == 8 && size == 1));
    let valid_data = (initial && !(op == 1 && size == 1 && fin)) || resume;
    let expected = prior != 3 && !masked && !reserved && (valid_data || control);
    var post = out[..] == "keep" && event == 0 && r.stopped && r.pending.len == 0;
    if expected {
        let delivered = if fin { if op == 0 { prior } else { op } } else { 0 };
        let want = if !fin { "keep" } else if op == 0 { "keepxa" } else if size == 0 { "keepa" } else { "keep\x03\xe8" };
        let held = if op == 8 { 0 } else if control { prior } else if fin { 0 } else if op == 0 { prior } else { op };
        post = n == f.len && event == delivered && out[..] == want && r.kind == held && r.stopped == (op == 8);
    }
    law(index, expected, n > 0, post);
}
fn http_law(index: i64, flags: i64) {
    var s = str("HTTP/1.1 ");
    s.append(if (flags & 1) == 0 { "101 Switching Protocols" } else { "200 OK" });
    s.append("\r\nUpgrade: "); s.append(if (flags & 2) == 0 { "WebSocket" } else { "h2c" });
    s.append("\r\nConnection: "); s.append(if (flags & 4) == 0 { "keep-alive, Upgrade" } else { "upgraded" });
    let valid = "\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=";
    s.append(if (flags & 8) == 0 { valid } else { "\r\nSec-WebSocket-Accept: wrong" });
    if (flags & 16) != 0 { s.append(valid); }
    if (flags & 32) != 0 { s.append("\r\nSec-WebSocket-Extensions: permessage-deflate"); }
    if (flags & 64) != 0 { s.append("\r\nSec-WebSocket-Protocol: test"); }
    s.append("\r\n\r\n\x82\x00");
    let got = rpc_websocket::upgraded(s, "the sample nonce");
    law(index, flags == 0, got > 0, if flags == 0 { got == s.len - 2 } else { got == -1 });
}
fn bad_law(index: i64, issue: i64, mask: i64, stop: i64) {
    let frames = ["\x82\x7e\x00\x7d", "\x82\x7f\0\0\0\0\0\0\xff\xff", "\x82\x7f\x80\0\0\0\0\0\0\0", "\x81\x02\xc0\x80", "\x81\x03\xed\xa0\x80", "\x81\x01\xc3", "\x88\x02\x03\xed", "\x88\x03\x03\xe8\xff", "\x09\x00", "\x89\x7e", "\x82\x04abcd", "\x82\x03abc"];
    var r = rpc_websocket::Receiver { .. }; var out = str("k");
    if stop == 1 { rpc_websocket::cancel(r); }
    let n, event = rpc_websocket::consume(r, frames[issue], mask == 1, 3, out);
    let ok = stop == 0 && mask == 0 && issue == 11;
    let post = if ok { n == 5 && event == 2 && out[..] == "kabc" } else { n < 0 && event == 0 && out[..] == "k" && r.stopped };
    law(index, ok, n > 0, post);
}
fn remotedialer_cases(start_index: i64) {
    var index = start_index;
    // 64 observations: rd_encode & rd_decode across all kinds, invalid kinds, bad connect/sync/pause payloads.
    for kind_i in 8 { for variant in 8 {
        let kind = if variant == 1 { 0 } else if variant == 2 { 9 } else { kind_i + 1 };
        let cid = if variant == 3 { -1 } else { 4 };
        var m = rpc_websocket::RDMessage { id: 100 + kind_i, conn_id: cid, kind: kind, deadline: 15000, .. };
        if kind == rpc_websocket::RD_DATA {
            m.payload.append("hello");
        } else if kind == rpc_websocket::RD_CONNECT {
            m.proto = if variant == 4 { "" } else { "tcp" };
            m.address = if variant == 5 { "bad addr" } else { "127.0.0.1:10250" };
        } else if kind == rpc_websocket::RD_ERROR {
            m.address = if variant == 6 { "EOF" } else { "dial failed" };
        } else if kind == rpc_websocket::RD_ADD_CLIENT || kind == rpc_websocket::RD_REMOVE_CLIENT {
            m.address = if variant == 4 { "nosession" } else { "node1/3" };
        } else if kind == rpc_websocket::RD_PAUSE || kind == rpc_websocket::RD_RESUME {
            if variant == 5 { m.payload.append("x"); }
        } else if kind == rpc_websocket::RD_SYNC_CONNS {
            if variant == 4 { m.payload.append("12345"); }
            else { assert(rpc_websocket::rd_encode_sync_ids([1, 2], m.payload)); }
        }
        var wire = str("pre");
        let enc_ok = rpc_websocket::rd_encode(m, wire);
        var exp = variant != 1 && variant != 2 && variant != 3;
        if kind == rpc_websocket::RD_CONNECT && (variant == 4 || variant == 5) { exp = false; }
        if (kind == rpc_websocket::RD_ADD_CLIENT || kind == rpc_websocket::RD_REMOVE_CLIENT) && variant == 4 { exp = false; }
        if (kind == rpc_websocket::RD_PAUSE || kind == rpc_websocket::RD_RESUME) && variant == 5 { exp = false; }
        if kind == rpc_websocket::RD_SYNC_CONNS && variant == 4 { exp = false; }
        var post = wire[..] == "pre";
        if exp && enc_ok {
            var dec = rpc_websocket::RDMessage { .. };
            post = rpc_websocket::rd_decode(wire[3..], dec) && dec.kind == kind && dec.conn_id == cid && dec.id == m.id;
        }
        law(index, exp, enc_ok, post); index += 1;
    } }

    // 64 observations: rd_authorize_target across protocols, hosts, ports, and allowlist rules.
    let protos = ["tcp", "tcp4", "tcp6", "udp"];
    let addrs = [
        "127.0.0.1:10250",
        "127.0.0.1:22",
        "169.254.169.254:10250",
        "[::1]:10250",
        "[::1]:80",
        "127.0.0.1:0",
        "127.0.0.1:70000",
        "noport",
    ];
    let rules: rpc_websocket::RDAllowRule[2] = [
        rpc_websocket::RDAllowRule { host: "127.0.0.1", port: 10250 },
        rpc_websocket::RDAllowRule { host: "::1", port: 10250 },
    ];
    for pi in 4 { for ai in 8 { for empty_rules in 2 {
        let got = if empty_rules == 1 {
            rpc_websocket::rd_authorize_target(protos[pi], addrs[ai], [])
        } else {
            rpc_websocket::rd_authorize_target(protos[pi], addrs[ai], rules[..])
        };
        let want = pi < 3 && empty_rules == 0 && (ai == 0 || ai == 3);
        law(index, want, got, protos[pi].len >= 3); index += 1;
    } } }

    // 64 observations: 32 rd_stale_ids + 32 upgrade_headers checks.
    for li in 4 { for pi in 8 {
        var loc: i64[>..] = [];
        if li == 0 { loc.push(1); loc.push(3); loc.push(5); }
        else if li == 1 { loc.push(1); loc.push(2); }
        else if li == 2 { loc.push(3); loc.push(1); } // unsorted
        else { loc.push(-1); loc.push(2); } // negative
        var pr: i64[>..] = [];
        if pi == 0 { pr.push(1); pr.push(5); }
        else if pi == 1 { pr.push(1); pr.push(2); pr.push(3); pr.push(5); }
        else if pi == 2 {}
        else if pi == 3 { pr.push(3); }
        else if pi == 4 { pr.push(5); pr.push(1); } // unsorted
        else if pi == 5 { pr.push(1); pr.push(1); } // duplicate
        else if pi == 6 { pr.push(-2); }
        else { pr.push(2); pr.push(5); }
        var stale: i64[>..] = [];
        stale.push(99);
        let ok = rpc_websocket::rd_stale_ids(loc, pr, stale);
        let want = li < 2 && (pi < 4 || pi == 7);
        var post = stale.len == 1 && stale[0] == 99;
        if want && ok {
            let want_len = if li == 0 && pi == 0 { 1 } else if li == 0 && pi == 1 { 0 } else if li == 0 && pi == 2 { 3 } else if li == 0 && pi == 3 { 2 } else if li == 0 && pi == 7 { 2 } else if li == 1 && pi == 0 { 1 } else if li == 1 && pi == 1 { 0 } else if li == 1 && pi == 2 { 2 } else if li == 1 && pi == 3 { 2 } else { 1 };
            post = stale.len == want_len;
        }
        law(index, want, ok, post); index += 1;
    } }
    let hdr_cases = [
        "",
        "X-Tunnel-Id: node1\r\n",
        "X-Tunnel-Id: node1\r\nAuthorization: Bearer tok\r\n",
        "X-Tunnel-Id: node1",
        "Host: evil\r\n",
        "Upgrade: h2c\r\n",
        "Sec-WebSocket-Key: fixed\r\n",
        "Bad Header: v\r\n",
    ];
    for hi in 8 { for path_bad in 2 { for host_bad in 2 {
        var nonce: u8[16] = [0; 16];
        var out = str("stay");
        let h = if host_bad == 1 { "bad host" } else { "127.0.0.1:33795" };
        let p = if path_bad == 1 { "relative" } else { "/connect" };
        let ok = rpc_websocket::upgrade_headers(h, p, hdr_cases[hi], nonce, out);
        let want = hi < 3 && path_bad == 0 && host_bad == 0;
        let post = if want { starts_with(out, "stayGET /connect HTTP/1.1\r\n") } else { out[..] == "stay" };
        law(index, want, ok, post); index += 1;
    } } }
}
