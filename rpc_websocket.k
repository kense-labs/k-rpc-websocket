namespace rpc_websocket;

import std;
import os;
import base64;
import .internal.ws_utf8;

fn read_message(frame: const u8[:], masked: bool, limit: i64, out: u8[>..]&) -> i64 {
    if frame.len < 2 || (frame[0] != 129 && frame[0] != 130) || limit < 0 { return -1; }
    var r = Receiver { .. };
    let used, event = consume(r, frame, masked, if limit > 65535 { 65535 } else { limit }, out);
    return if used > 0 && event != 0 { used } else { -1 };
}

// RFC 6455 uses SHA-1 on exactly 24 bytes of base64 and the 36 byte GUID.
fn rotate(x: u32, n: i64) -> u32 { return (x << n) | (x >> (32 - n)); }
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
fn lower(s: const u8[:]) -> u8[>..] {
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
fn allowed(op: i64) -> bool { return op == 0 || op == 1 || op == 2 || op == 8 || op == 9 || op == 10; }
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
fn cancel(r: Receiver&) {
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
