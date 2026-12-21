namespace rpc_websocket;

import std;
import os;
import net;
import base64;
import .internal.ws_utf8;

inline fn read_message(frame: const u8[:], masked: bool, limit: i64, out: u8[>..]&) -> i64 {
    if frame.len < 2 || (frame[0] != 129 && frame[0] != 130) || limit < 0 { return -1; }
    var r = Receiver { .. };
    let used, event = consume(r, frame, masked, if limit > 65535 { 65535 } else { limit }, out);
    return if used > 0 && event != 0 { used } else { -1 };
}

// RFC 6455 uses SHA-1 on exactly 24 bytes of base64 and the 36 byte GUID.
inline fn rotate(x: u32, n: i64) -> u32 { return (x << n) | (x >> (32 - n)); }
fn accept_value(nonce: const u8[:], out: u8[>..]&) -> bool {
    if nonce.len != 16 { return false; }
    var bytes = str(""); base64::encode(bytes, nonce);
    bytes.append("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    bytes.push(128); for i in 65 { bytes.push(0); } bytes.push(1); bytes.push(224);
    var h: u32[5] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0];
    for chunk in 2 {
        var w: u32[80] = [0; 80];
        for i in 16 { for j in 4 { w[i] = (w[i] << 8) | bytes[chunk * 64 + i * 4 + j]; } }
        for i in 16..80 { w[i] = rotate(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1); }
        var a = h[0]; var b = h[1]; var c = h[2]; var d = h[3]; var e = h[4];
        for i in 80 {
            var f = b ^ c ^ d; var k: u32 = 0xca62c1d6;
            if i < 20 { f = (b & c) | ((~b) & d); k = 0x5a827999; }
            else if i < 40 { k = 0x6ed9eba1; }
            else if i < 60 { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc; }
            let t = rotate(a, 5) + f + e + k + w[i];
            e = d; d = c; c = rotate(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
    }
    var digest: u8[20] = [0; 20];
    for i in 20 { digest[i] = (h[i / 4] >> (24 - 8 * (i % 4))) as! u8; }
    base64::encode(out, digest); return true;
}
fn upgrade(host: const u8[:], path: const u8[:], nonce: u8[:], out: u8[>..]&) -> bool {
    if nonce.len != 16 || host.len == 0 || host.len > 260 || path.len == 0 || path.len > 4096 || path[0] != '/' { return false; }
    for c in host { if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == ':' || c == '[' || c == ']') { return false; } }
    for c in path { if c < 33 || c > 126 || c == '#' { return false; } }
    if !random_bytes(nonce) { return false; }
    out.append(str("GET ", path, " HTTP/1.1\r\nHost: ", host, "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "));
    base64::encode(out, nonce); out.append("\r\n\r\n"); return true;
}
inline fn lower(s: const u8[:]) -> u8[>..] {
    var out = str(""); for c in s { if c >= 65 && c <= 90 { out.push(c + 32); } else { out.push(c); } }
    return out;
}
// Bytes consumed, 0 for a partial header, -1 for rejection. Leave any frame
// coalesced with the HTTP response in the caller's receive buffer.
fn upgraded(raw: const u8[:], nonce: const u8[:]) -> i64 {
    let n = if raw.len > 16384 { 16384 } else { raw.len };
    let end = find(raw[..n], "\r\n\r\n");
    if end < 0 { return if n == 16384 { -1 } else { 0 }; }
    var expected = str(""); if !accept_value(nonce, expected) { return -1; }
    var status = false; var protocol = false; var conn = false; var accepted = false;
    for line in split(raw[..end], "\r\n") {
        for c in line { if (c < 32 && c != 9) || c == 127 { return -1; } }
        if !status {
            if !starts_with(line, "HTTP/1.1 101 ") { return -1; }
            status = true; continue;
        }
        let name, value, ok = split_once(line, ':'); if !ok || name.len == 0 { return -1; }
        for c in name { if c <= 32 || c >= 127 { return -1; } }
        let key = lower(name);
        if key[..] == "upgrade" {
            let proto = lower(trim(value)); if protocol || proto[..] != "websocket" { return -1; } protocol = true;
        } else if key[..] == "connection" {
            for item in split(value, ',') { let token = lower(trim(item)); if token[..] == "upgrade" { conn = true; } }
        } else if key[..] == "sec-websocket-accept" {
            if accepted || trim(value) != expected[..] { return -1; } accepted = true;
        } else if key[..] == "sec-websocket-extensions" || key[..] == "sec-websocket-protocol" || key[..] == "transfer-encoding" || key[..] == "content-length" { return -1; }
    }
    return if status && protocol && conn && accepted { end + 4 } else { -1 };
}

root struct Receiver {
    pending: u8[>..]          = [], kind: i64 = 0, stopped: bool = false,
    text:    ws_utf8::Decoder = ws_utf8::Decoder { .. },
}
fn websocket_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "incomplete"; }
    if rc == -1 { return "protocol error"; }
    if rc == -2 { return "message budget exceeded"; }
    if rc == -3 { return "closed"; }
    if rc == -4 { return "invalid text"; }
    return "ok";
}
fn close_ok(body: const u8[:]) -> bool {
    if body.len == 0 { return true; }
    if body.len == 1 { return false; }
    let code = (body[0] as i64) * 256 + body[1];
    if !((code >= 1000 && code <= 1014 && code != 1004 && code != 1005 && code != 1006) || (code >= 3000 && code <= 4999)) { return false; }
    return ws_utf8::valid(body[2..]);
}
inline fn allowed(op: i64) -> bool { return op == 0 || op == 1 || op == 2 || op == 8 || op == 9 || op == 10; }
// Caller chooses data fragmentation. Every client frame gets its own mask.
fn encode_frame(op: i64, fin: bool, client: bool, data: const u8[:], out: u8[>..]&) -> bool {
    if !allowed(op) || data.len > 16777216 || (op >= 8 && (!fin || data.len > 125)) { return false; }
    if (op == 8 && !close_ok(data)) || (op == 1 && fin && !ws_utf8::valid(data)) { return false; }
    var key: u8[4] = [0; 4]; if client && !random_bytes(key) { return false; }
    out.push((op + (if fin { 128 } else { 0 })) as u8);
    let bit = if client { 128 } else { 0 };
    if data.len < 126 { out.push((bit + data.len) as u8); }
    else {
        let width = if data.len <= 65535 { 2 } else { 8 };
        out.push((bit + (if width == 2 { 126 } else { 127 })) as u8);
        for i in width { out.push((data.len >> (8 * (width - 1 - i))) as! u8); }
    }
    if client { out.append(key); }
    for i in data.len { out.push(data[i] ^ key[i % 4]); }
    return true;
}
inline fn cancel(r: Receiver&) {
    r.pending.clear(); r.kind = 0; r.stopped = true; r.text = ws_utf8::Decoder { .. };
}
fn fail(r: Receiver&, code: i64) -> i64, i64 { cancel(r); return code, 0; }
// Return consumed bytes and event opcode. Partial frames consume nothing.
// Event 0 means a data fragment was retained. Control frames are delivered
// independently and do not finish a fragmented data message.
fn consume(r: Receiver&, wire: const u8[:], masked: bool, limit: i64, out: u8[>..]&) -> i64, i64 {
    if r.stopped { return -3, 0; }
    if limit < 0 || limit > 16777216 || r.pending.len > limit { return fail(r, -2); }
    if wire.len < 2 { return 0, 0; }
    let op = (wire[0] & 15) as i64; let fin = (wire[0] & 128) != 0;
    if !allowed(op) || (wire[0] & 112) != 0 || ((wire[1] & 128) != 0) != masked { return fail(r, -1); }
    if op < 8 && (op == 0) != (r.kind != 0) { return fail(r, -1); }
    var n = (wire[1] & 127) as i64; var start = 2;
    if op >= 8 && (!fin || n > 125) { return fail(r, -1); }
    if n >= 126 {
        let width = if n == 126 { 2 } else { 8 };
        start += width; if wire.len < start { return 0, 0; }
        if width == 8 && wire[2] >= 128 { return fail(r, -1); }
        n = 0; for i in width { n = n * 256 + wire[2 + i]; }
        if n < 126 || (width == 8 && n <= 65535) { return fail(r, -1); }
    }
    if op < 8 && n > limit - r.pending.len { return fail(r, -2); }
    let body = start + (if masked { 4 } else { 0 });
    if wire.len < body + n { return 0, 0; }
    var payload = str("");
    if masked { for i in n { payload.push(wire[body + i] ^ wire[start + i % 4]); } }
    else { payload.append(wire[body..body + n]); }
    if op >= 8 {
        if op == 8 {
            if !close_ok(payload) { return fail(r, -1); }
            cancel(r);
        }
        out.append(payload); return body + n, op;
    }
    if op != 0 { r.kind = op; }
    if r.kind == 1 && (!ws_utf8::feed(r.text, payload) || (fin && !ws_utf8::finish(r.text))) { return fail(r, -4); }
    if !fin { r.pending.append(payload); return body + n, 0; }
    let event = r.kind;
    out.append(r.pending); out.append(payload);
    r.pending.clear(); r.kind = 0; r.text = ws_utf8::Decoder { .. };
    return body + n, event;
}

// --- Rancher remotedialer reverse WebSocket tunnel protocol ---

let RD_DATA:          i64 = 1;
let RD_CONNECT:       i64 = 2;
let RD_ERROR:         i64 = 3;
let RD_ADD_CLIENT:    i64 = 4;
let RD_REMOVE_CLIENT: i64 = 5;
let RD_PAUSE:         i64 = 6;
let RD_RESUME:        i64 = 7;
let RD_SYNC_CONNS:    i64 = 8;

fn upgrade_headers(host: const u8[:], path: const u8[:], extra_headers: const u8[:], nonce: u8[:], out: u8[>..]&) -> bool {
    if nonce.len != 16 || host.len == 0 || host.len > 260 || path.len == 0 || path.len > 4096 || path[0] != '/' || extra_headers.len > 8192 { return false; }
    for c in host { if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == ':' || c == '[' || c == ']') { return false; } }
    for c in path { if c < 33 || c > 126 || c == '#' { return false; } }
    var extra = str("");
    if extra_headers.len > 0 {
        if !ends_with(extra_headers, "\r\n") { return false; }
        let trimmed = extra_headers[..extra_headers.len - 2];
        for line in split(trimmed, "\r\n") {
            let k, v, ok = split_once(line, ':');
            if !ok || k.len == 0 || k.len > 63 || v.len > 511 { return false; }
            for c in k { if c <= 32 || c >= 127 { return false; } }
            for c in v { if (c < 32 && c != 9) || c == 127 { return false; } }
            let lk = lower(k);
            if lk[..] == "host" || lk[..] == "upgrade" || lk[..] == "connection" || lk[..] == "sec-websocket-key" || lk[..] == "sec-websocket-version" || lk[..] == "content-length" || lk[..] == "transfer-encoding" { return false; }
            extra.append(line); extra.append("\r\n");
        }
    }
    if !random_bytes(nonce) { return false; }
    out.append(str("GET ", path, " HTTP/1.1\r\nHost: ", host, "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "));
    base64::encode(out, nonce);
    out.append("\r\n");
    out.append(extra);
    out.append("\r\n");
    return true;
}

fn put_varint(v: i64, out: u8[>..]&) {
    var ux: u64 = (v as u64) << 1;
    if v < 0 { ux = ~ux; }
    while ux >= 0x80 {
        out.push(((ux & 0x7f) | 0x80) as! u8);
        ux = ux >> 7;
    }
    out.push(ux as! u8);
}

fn read_varint(s: const u8[:], pos: i64&, out: i64&) -> bool {
    var ux:    u64 = 0;
    var shift: u64 = 0;
    var i = pos;
    for step in 10 {
        if i >= s.len { return false; }
        let b = s[i];
        i += 1;
        if b < 0x80 {
            if step == 9 && b > 1 { return false; }
            ux |= (b as u64) << shift;
            var x = (ux >> 1) as i64;
            if (ux & 1) != 0 { x = ~x; }
            pos = i;
            out = x;
            return true;
        }
        ux |= ((b & 0x7f) as u64) << shift;
        shift += 7;
    }
    return false;
}

root struct RDMessage {
    id:       i64       = 0,
    conn_id:  i64       = 0,
    kind:     i64       = 0,
    deadline: i64       = 15000,
    proto:    u8[..15]  = "",
    address:  u8[..266] = "",
    payload:  u8[>..]   = [],
}

fn rd_encode(m: const RDMessage&, out: u8[>..]&) -> bool {
    if m.kind < RD_DATA || m.kind > RD_SYNC_CONNS || m.conn_id < 0 { return false; }
    var body: u8[>..] = [];
    if m.kind == RD_DATA {
        if m.payload.len > 16777216 { return false; }
        body.append(m.payload);
    } else if m.kind == RD_CONNECT {
        if m.proto.len == 0 || m.address.len == 0 || m.proto.len + 1 + m.address.len > 266 { return false; }
        for c in m.proto { if c <= 32 || c >= 127 || c == '/' { return false; } }
        for c in m.address { if c <= 32 || c >= 127 { return false; } }
        body.append(m.proto); body.push('/'); body.append(m.address);
    } else if m.kind == RD_ERROR {
        if m.address.len > 100 { return false; }
        body.append(m.address);
    } else if m.kind == RD_ADD_CLIENT || m.kind == RD_REMOVE_CLIENT {
        if m.address.len == 0 || m.address.len > 100 { return false; }
        let ck, sk, ok = split_once(m.address, '/');
        let n, good = parse_int(sk);
        if !ok || ck.len == 0 || !good || n < 0 { return false; }
        body.append(m.address);
    } else if m.kind == RD_PAUSE || m.kind == RD_RESUME {
        if m.payload.len != 0 || m.address.len != 0 { return false; }
    } else if m.kind == RD_SYNC_CONNS {
        if m.payload.len % 8 != 0 || m.payload.len > 65536 { return false; }
        body.append(m.payload);
    }
    var buf: u8[>..] = [];
    put_varint(m.id, buf);
    put_varint(m.conn_id, buf);
    put_varint(m.kind, buf);
    if m.kind == RD_DATA || m.kind == RD_CONNECT { put_varint(m.deadline, buf); }
    buf.append(body);
    out.append(buf);
    return true;
}

fn rd_decode(wire: const u8[:], out: RDMessage&) -> bool {
    var pos: i64 = 0;
    var id:  i64 = 0; var cid: i64 = 0; var kind: i64 = 0; var dl: i64 = 15000;
    if !read_varint(wire, pos, id) || !read_varint(wire, pos, cid) || !read_varint(wire, pos, kind) { return false; }
    if kind < RD_DATA || kind > RD_SYNC_CONNS || cid < 0 { return false; }
    if kind == RD_DATA || kind == RD_CONNECT {
        if !read_varint(wire, pos, dl) { return false; }
    }
    let rem = wire[pos..];
    var m = RDMessage { id: id, conn_id: cid, kind: kind, deadline: dl, .. };
    if kind == RD_DATA {
        if rem.len > 16777216 { return false; }
        m.payload.append(rem);
    } else if kind == RD_CONNECT {
        if rem.len == 0 || rem.len > 266 { return false; }
        let p, a, ok = split_once(rem, '/');
        if !ok || p.len == 0 || p.len > 15 || a.len == 0 { return false; }
        for c in p { if c <= 32 || c >= 127 { return false; } }
        for c in a { if c <= 32 || c >= 127 { return false; } }
        m.proto = p; m.address = a;
    } else if kind == RD_ERROR {
        if rem.len > 100 { return false; }
        m.address = rem;
    } else if kind == RD_ADD_CLIENT || kind == RD_REMOVE_CLIENT {
        if rem.len == 0 || rem.len > 100 { return false; }
        let ck, sk, ok = split_once(rem, '/');
        let n, good = parse_int(sk);
        if !ok || ck.len == 0 || !good || n < 0 { return false; }
        m.address = rem;
    } else if kind == RD_PAUSE || kind == RD_RESUME {
        if rem.len != 0 { return false; }
    } else if kind == RD_SYNC_CONNS {
        if rem.len % 8 != 0 || rem.len > 65536 { return false; }
        m.payload.append(rem);
    }
    out.id = m.id; out.conn_id = m.conn_id; out.kind = m.kind; out.deadline = m.deadline;
    out.proto = m.proto; out.address = m.address; out.payload.clear(); out.payload.append(m.payload);
    return true;
}

fn rd_encode_sync_ids(ids: const i64[:], out: u8[>..]&) -> bool {
    if ids.len > 8192 { return false; }
    for i in ids.len {
        if ids[i] < 0 || (i > 0 && ids[i] <= ids[i - 1]) { return false; }
    }
    for id in ids {
        let u = id as u64;
        for b in 8 { out.push(((u >> ((8 * b) as u64)) & 0xff) as! u8); }
    }
    return true;
}

fn rd_decode_sync_ids(payload: const u8[:], out: i64[>..]&) -> bool {
    if payload.len % 8 != 0 || payload.len > 65536 { return false; }
    var staged: i64[>..] = [];
    var off = 0;
    while off < payload.len {
        var u: u64 = 0;
        for b in 8 { u |= (payload[off + b] as u64) << ((8 * b) as u64); }
        let v = u as i64;
        if v < 0 || (staged.len > 0 && v <= staged[staged.len - 1]) { return false; }
        staged.push(v);
        off += 8;
    }
    out.clear();
    for id in staged { out.push(id); }
    return true;
}

fn rd_stale_ids(local_sorted: const i64[:], peer_sorted: const i64[:], stale_out: i64[>..]&) -> bool {
    for i in local_sorted.len { if local_sorted[i] < 0 || (i > 0 && local_sorted[i] <= local_sorted[i - 1]) { return false; } }
    for i in peer_sorted.len { if peer_sorted[i] < 0 || (i > 0 && peer_sorted[i] <= peer_sorted[i - 1]) { return false; } }
    var res: i64[>..] = [];
    var i = 0; var j = 0;
    while i < local_sorted.len && j < peer_sorted.len {
        if local_sorted[i] < peer_sorted[j] { res.push(local_sorted[i]); i += 1; }
        else if local_sorted[i] > peer_sorted[j] { j += 1; }
        else { i += 1; j += 1; }
    }
    while i < local_sorted.len { res.push(local_sorted[i]); i += 1; }
    stale_out.clear();
    for id in res { stale_out.push(id); }
    return true;
}

struct RDAllowRule { host: u8[..253] = "", port: i32 = 0 }

fn rd_split_host_port(addr: const u8[:], host_out: u8[>..]&, port_out: i32&) -> bool {
    if addr.len < 3 || addr.len > 266 { return false; }
    var host_slice = addr[..0];
    var port_slice = addr[..0];
    if addr[0] == '[' {
        let rb = find(addr, "]:");
        if rb < 2 || rb + 2 >= addr.len { return false; }
        host_slice = addr[1..rb];
        port_slice = addr[rb + 2..];
    } else {
        let col = find(addr, ":");
        if col < 1 || col + 1 >= addr.len || find(addr[col + 1..], ":") >= 0 { return false; }
        host_slice = addr[..col];
        port_slice = addr[col + 1..];
    }
    if host_slice.len > 253 || port_slice.len == 0 || port_slice.len > 5 { return false; }
    for c in host_slice { if c <= 32 || c >= 127 { return false; } }
    for c in port_slice { if c < '0' || c > '9' { return false; } }
    let p, ok = parse_int(port_slice);
    if !ok || p < 1 || p > 65535 { return false; }
    let owned_host = str(host_slice);
    host_out.clear();
    host_out.append(owned_host);
    port_out = p as! i32;
    return true;
}

fn rd_authorize_target(proto: const u8[:], addr: const u8[:], rules: const RDAllowRule[:]) -> bool {
    if proto != "tcp" && proto != "tcp4" && proto != "tcp6" { return false; }
    var host = str("");
    var port: i32 = 0;
    if !rd_split_host_port(addr, host, port) { return false; }
    for i in rules.len {
        if rules[i].port == port && rules[i].host[..] == host { return true; }
    }
    return false;
}

struct RDConn { active: bool = false, conn_id: i64 = 0, fd: i64 = -1, paused: bool = false }

root struct RDSession {
    ws_fd:     i64        = -1,
    next_id:   i64        = 1,
    closed:    bool       = false,
    ws_rx:     u8[>..]    = [],
    conns:     RDConn[16] = [RDConn { .. }; 16],
    accepted:  i64        = 0,
    denied:    i64        = 0,
    rx_frames: i64        = 0,
}

fn rd_session_close_all(s: RDSession&) {
    for i in 16 {
        if s.conns[i].active && s.conns[i].fd > 0 { net::close(s.conns[i].fd); }
        s.conns[i] = RDConn { .. };
    }
    if s.ws_fd > 0 { net::close(s.ws_fd); s.ws_fd = -1; }
    s.closed = true;
}

fn rd_send_msg(s: RDSession&, m: RDMessage&) -> bool {
    m.id = s.next_id;
    s.next_id += 1;
    var raw: u8[>..] = [];
    if !rd_encode(m, raw) { return false; }
    var frame: u8[>..] = [];
    if !encode_frame(2, true, true, raw, frame) { return false; }
    return net::write_all(s.ws_fd, frame);
}

fn rd_send_error(s: RDSession&, conn_id: i64, reason: const u8[:]) -> bool {
    var m = RDMessage { conn_id: conn_id, kind: RD_ERROR, address: reason, .. };
    return rd_send_msg(s, m);
}

inline fn rd_find_conn(s: const RDSession&, conn_id: i64) -> i64 {
    for i in 16 { if s.conns[i].active && s.conns[i].conn_id == conn_id { return i; } }
    return -1;
}

fn rd_client_connect(host: const u8[:], port: i32, path: const u8[:], extra_headers: const u8[:], timeout_ms: i32, out: RDSession&) -> i64 {
    if port < 1 || port > 65535 || timeout_ms <= 0 { return -1; }
    var nonce: u8[16] = [0; 16];
    var req = str("");
    let host_hdr = str(host, ":", port);
    if !upgrade_headers(host_hdr, path, extra_headers, nonce, req) { return -1; }
    let fd = net::connect_tcp(host, port, timeout_ms);
    if fd <= 0 { return -3; }
    if !net::set_timeout(fd, timeout_ms, timeout_ms) || !net::write_all(fd, req) { net::close(fd); return -1; }
    var rx: u8[>..] = [];
    let start = clock_ns();
    loop {
        let left = timeout_ms - (clock_ns() - start) / 1000000;
        if left <= 0 || net::poll_read(fd, left as! i32) <= 0 { net::close(fd); return -3; }
        if net::read(fd, rx, 4096) <= 0 { net::close(fd); return -1; }
        let hdr_len = upgraded(rx, nonce);
        if hdr_len < 0 { net::close(fd); return -1; }
        if hdr_len > 0 {
            out.ws_fd = fd; out.next_id = 1; out.closed = false; out.accepted = 0; out.denied = 0; out.rx_frames = 0;
            for i in 16 { out.conns[i] = RDConn { .. }; }
            out.ws_rx.clear();
            if rx.len > hdr_len { out.ws_rx.append(rx[hdr_len..]); }
            return 0;
        }
    }
}

fn rd_client_step(s: RDSession&, r: Receiver&, rules: const RDAllowRule[:], poll_ms: i32) -> i64 {
    if s.closed || s.ws_fd <= 0 { return -3; }
    if net::poll_read(s.ws_fd, poll_ms) > 0 {
        let got = net::read(s.ws_fd, s.ws_rx, 16384);
        if got <= 0 { rd_session_close_all(s); return 0; }
    }
    loop {
        if s.ws_rx.len == 0 { break; }
        var body: u8[>..] = [];
        let used, ev = consume(r, s.ws_rx, false, 16777216, body);
        if used < 0 { rd_session_close_all(s); return used; }
        if used == 0 { break; }
        var rest: u8[>..] = [];
        if used < s.ws_rx.len { rest.append(s.ws_rx[used..]); }
        s.ws_rx = copy(rest);
        if ev == 0 { continue; }
        s.rx_frames += 1;
        if ev == 9 {
            var pong: u8[>..] = [];
            if !encode_frame(10, true, true, body, pong) || !net::write_all(s.ws_fd, pong) { rd_session_close_all(s); return -1; }
            continue;
        }
        if ev == 10 { continue; }
        if ev == 8 {
            var reply: u8[>..] = [];
            if encode_frame(8, true, true, body, reply) { let sent = net::write_all(s.ws_fd, reply); }
            rd_session_close_all(s);
            return 0;
        }
        if ev != 2 { rd_session_close_all(s); return -1; }
        var msg = RDMessage { .. };
        if !rd_decode(body, msg) { rd_session_close_all(s); return -1; }
        if msg.kind == RD_CONNECT {
            if !rd_authorize_target(msg.proto, msg.address, rules) {
                s.denied += 1;
                if !rd_send_error(s, msg.conn_id, "connect not allowed") { rd_session_close_all(s); return -1; }
                continue;
            }
            var slot = -1;
            for i in 16 { if !s.conns[i].active { slot = i; break; } }
            if slot < 0 || rd_find_conn(s, msg.conn_id) >= 0 {
                if !rd_send_error(s, msg.conn_id, "connection slots full") { rd_session_close_all(s); return -1; }
                continue;
            }
            var thost = str(""); var tport: i32 = 0;
            if !rd_split_host_port(msg.address, thost, tport) {
                if !rd_send_error(s, msg.conn_id, "invalid address") { rd_session_close_all(s); return -1; }
                continue;
            }
            let tfd = net::connect_tcp(thost, tport, 5000);
            if tfd <= 0 {
                if !rd_send_error(s, msg.conn_id, "dial failed") { rd_session_close_all(s); return -1; }
                continue;
            }
            let ok_to = net::set_timeout(tfd, 5000, 5000);
            s.conns[slot] = RDConn { active: true, conn_id: msg.conn_id, fd: tfd, paused: false };
            s.accepted += 1;
        } else if msg.kind == RD_DATA {
            let slot = rd_find_conn(s, msg.conn_id);
            if slot < 0 {
                if !rd_send_error(s, msg.conn_id, "connection not found") { rd_session_close_all(s); return -1; }
                continue;
            }
            if msg.payload.len > 0 && !net::write_all(s.conns[slot].fd, msg.payload) {
                net::close(s.conns[slot].fd);
                s.conns[slot] = RDConn { .. };
                if !rd_send_error(s, msg.conn_id, "write failed") { rd_session_close_all(s); return -1; }
            }
        } else if msg.kind == RD_PAUSE {
            let slot = rd_find_conn(s, msg.conn_id);
            if slot >= 0 { s.conns[slot].paused = true; }
        } else if msg.kind == RD_RESUME {
            let slot = rd_find_conn(s, msg.conn_id);
            if slot >= 0 { s.conns[slot].paused = false; }
        } else if msg.kind == RD_ERROR {
            let slot = rd_find_conn(s, msg.conn_id);
            if slot >= 0 {
                net::close(s.conns[slot].fd);
                s.conns[slot] = RDConn { .. };
            }
        } else if msg.kind == RD_SYNC_CONNS {
            var peer_ids: i64[>..] = [];
            if !rd_decode_sync_ids(msg.payload, peer_ids) { rd_session_close_all(s); return -1; }
            for i in 16 {
                if !s.conns[i].active { continue; }
                var kept = false;
                for pid in peer_ids { if pid == s.conns[i].conn_id { kept = true; break; } }
                if !kept {
                    net::close(s.conns[i].fd);
                    s.conns[i] = RDConn { .. };
                }
            }
        }
    }
    // Forward readable bytes from active non-paused local TCP targets back through the WS tunnel.
    for i in 16 {
        if !s.conns[i].active || s.conns[i].paused { continue; }
        if net::poll_read(s.conns[i].fd, 0) > 0 {
            var chunk: u8[>..] = [];
            let n = net::read(s.conns[i].fd, chunk, 16384);
            let cid = s.conns[i].conn_id;
            if n > 0 {
                var dm = RDMessage { conn_id: cid, kind: RD_DATA, payload: copy(chunk), .. };
                if !rd_send_msg(s, dm) { rd_session_close_all(s); return -1; }
            } else {
                net::close(s.conns[i].fd);
                s.conns[i] = RDConn { .. };
                let reason = if n == 0 { "EOF" } else { "read failed" };
                if !rd_send_error(s, cid, reason) { rd_session_close_all(s); return -1; }
            }
        }
    }
    return 1;
}
