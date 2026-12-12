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
