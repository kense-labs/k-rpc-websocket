import std;
import rpc_websocket from "..";
import net;

fn main() {
    handshake();
    isolation();
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    let c = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000);
    assert(c > 0 && peer > 0); defer net::close(peer); defer net::close(c);
    assert(net::set_timeout(c, 1000, 1000) && net::set_timeout(peer, 1000, 1000));

    let frame: u8[11] = [129, 133, 55, 250, 33, 61, 127, 159, 77, 81, 88];
    assert(net::write(c, frame) == 11); var data: u8[>..] = []; while data.len < 11 { assert(net::read(peer, data, 11 - data.len) > 0); }
    var out: u8[>..] = []; assert(rpc_websocket::read_message(data, true, 5, out) == 11 && out[..] == "Hello");
    assert(rpc_websocket::read_message(data[..10], true, 5, out) == -1 && out.len == 5);
    session(c, peer);
    remotedialer_checks();
    print("E2E OK");
}
fn remotedialer_checks() {
    // Varint + RDMessage roundtrips across Connect, Data, Error, Pause, Resume, SyncConnections.
    var wire: u8[>..] = [];
    let conn_m = rpc_websocket::RDMessage { id: 7, conn_id: 2, kind: rpc_websocket::RD_CONNECT, deadline: 15000, proto: "tcp", address: "127.0.0.1:10250", .. };
    assert(rpc_websocket::rd_encode(conn_m, wire));
    var dec = rpc_websocket::RDMessage { .. };
    assert(rpc_websocket::rd_decode(wire, dec) && dec.id == 7 && dec.conn_id == 2 && dec.kind == rpc_websocket::RD_CONNECT && dec.proto[..] == "tcp" && dec.address[..] == "127.0.0.1:10250");

    // SyncConnections little-endian int64[] and stale ID diff.
    var sync_bytes: u8[>..] = [];
    let local_ids: i64[3] = [2, 5, 9];
    let peer_ids:  i64[2] = [2, 9];
    assert(rpc_websocket::rd_encode_sync_ids(local_ids[..], sync_bytes) && sync_bytes.len == 24);
    var parsed_ids: i64[>..] = [];
    assert(rpc_websocket::rd_decode_sync_ids(sync_bytes, parsed_ids) && parsed_ids.len == 3 && parsed_ids[1] == 5);
    var stale: i64[>..] = [];
    assert(rpc_websocket::rd_stale_ids(local_ids[..], peer_ids[..], stale) && stale.len == 1 && stale[0] == 5);

    // Authorizer rules: exact host + port match, default deny.
    let rules: rpc_websocket::RDAllowRule[2] = [
        rpc_websocket::RDAllowRule { host: "127.0.0.1", port: 10250 },
        rpc_websocket::RDAllowRule { host: "::1", port: 10250 },
    ];
    assert(rpc_websocket::rd_authorize_target("tcp", "127.0.0.1:10250", rules[..]));
    assert(rpc_websocket::rd_authorize_target("tcp6", "[::1]:10250", rules[..]));
    assert(!rpc_websocket::rd_authorize_target("tcp", "127.0.0.1:22", rules[..]));
    assert(!rpc_websocket::rd_authorize_target("tcp", "169.254.169.254:10250", rules[..]));
    assert(!rpc_websocket::rd_authorize_target("udp", "127.0.0.1:10250", rules[..]));

    // Custom header upgrade allows x-tunnel-id and rejects hop-by-hop override.
    var nonce: u8[16] = [0; 16]; var req = str("");
    assert(rpc_websocket::upgrade_headers("127.0.0.1:33795", "/connect", "X-Tunnel-Id: node1\r\n", nonce, req));
    assert(find(req, "X-Tunnel-Id: node1\r\n") >= 0);
    var bad_req = str("keep");
    assert(!rpc_websocket::upgrade_headers("127.0.0.1:33795", "/connect", "Host: evil\r\n", nonce, bad_req) && bad_req[..] == "keep");
    // Exercise upgrade(), diagnostics, 4-byte UTF-8, varint overflow, all RDMessage kinds, and rd_stale_ids > branch.
    var upg = str("");
    assert(rpc_websocket::upgrade("example.com", "/ws", nonce, upg) && find(upg, "Sec-WebSocket-Key:") >= 0);
    assert(rpc_websocket::websocket_diagnostic(1) == "ok" && rpc_websocket::websocket_diagnostic(-3) == "closed" && rpc_websocket::websocket_diagnostic(-4) == "invalid text");
    var r4 = rpc_websocket::Receiver { .. }; var o4 = str("");
    let n4, op4 = rpc_websocket::consume(r4, "\x81\x04\xf0\x9f\x98\x80", false, 16, o4);
    assert(n4 == 6 && op4 == 1 && o4[..] == "😀");
    var dm = rpc_websocket::RDMessage { .. };
    assert(!rpc_websocket::rd_decode("\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80", dm));
    // RD_DATA, RD_ERROR, RD_ADD_CLIENT, RD_REMOVE_CLIENT, RD_PAUSE, RD_RESUME, RD_SYNC_CONNS
    var w2: u8[>..] = [];
    var d1 = rpc_websocket::RDMessage { id: 1, conn_id: 2, kind: rpc_websocket::RD_DATA, payload: str("abc"), .. };
    assert(rpc_websocket::rd_encode(d1, w2) && rpc_websocket::rd_decode(w2, dm) && dm.payload[..] == "abc");
    w2.clear();
    var e1 = rpc_websocket::RDMessage { id: 2, conn_id: 2, kind: rpc_websocket::RD_ERROR, address: "boom", .. };
    assert(rpc_websocket::rd_encode(e1, w2) && rpc_websocket::rd_decode(w2, dm) && dm.address[..] == "boom");
    w2.clear();
    var a1 = rpc_websocket::RDMessage { id: 3, conn_id: 0, kind: rpc_websocket::RD_ADD_CLIENT, address: "node1/42", .. };
    assert(rpc_websocket::rd_encode(a1, w2) && rpc_websocket::rd_decode(w2, dm) && dm.address[..] == "node1/42");
    w2.clear();
    var p1 = rpc_websocket::RDMessage { id: 4, conn_id: 2, kind: rpc_websocket::RD_PAUSE, .. };
    assert(rpc_websocket::rd_encode(p1, w2) && rpc_websocket::rd_decode(w2, dm) && dm.kind == rpc_websocket::RD_PAUSE);
    w2.clear();
    var s1 = rpc_websocket::RDMessage { id: 5, conn_id: 0, kind: rpc_websocket::RD_SYNC_CONNS, payload: str("\x02\0\0\0\0\0\0\0"), .. };
    assert(rpc_websocket::rd_encode(s1, w2) && rpc_websocket::rd_decode(w2, dm) && dm.payload.len == 8);
    let l2: i64[2] = [5, 9]; let p2: i64[2] = [2, 9];
    stale.clear();
    assert(rpc_websocket::rd_stale_ids(l2[..], p2[..], stale) && stale.len == 1 && stale[0] == 5);
}
fn handshake() {
    let nonce = "the sample nonce"; var answer = str("");
    assert(rpc_websocket::accept_value(nonce, answer) && answer[..] == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
    let response = "HTTP/1.1 101 Switching Protocols\r\nConnection: keep-alive, Upgrade\r\nUpgrade: WebSocket\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n";
    for n in response.len { assert(rpc_websocket::upgraded(response[..n], nonce) == 0); }
    assert(rpc_websocket::upgraded(str(response, "tail"), nonce) == response.len);
}
fn send_event(c: i64, peer: i64, r: rpc_websocket::Receiver&, op: i64, fin: bool, data: const u8[:], expected: i64, want: const u8[:]) {
    var wire = str(""); assert(rpc_websocket::encode_frame(op, fin, true, data, wire));
    assert(net::write_all(c, wire));
    var received = str(""); var out = str("prior");
    while received.len < wire.len {
        let n = if wire.len - received.len < 4096 { wire.len - received.len } else { 4096 };
        assert(net::read(peer, received, n) > 0);
        let used, event = rpc_websocket::consume(r, received, true, 100000, out);
        if received.len < wire.len { assert(used == 0 && event == 0 && out[..] == "prior"); }
        else { assert(used == wire.len && event == expected && out[5..] == want); }
    }
}
fn session(c: i64, peer: i64) {
    var r = rpc_websocket::Receiver { .. };
    send_event(c, peer, r, 1, false, "\xe4", 0, "");
    send_event(c, peer, r, 9, true, "ping", 9, "ping");
    send_event(c, peer, r, 0, true, "\xb8\xad", 1, "中");
    send_event(c, peer, r, 2, true, "", 2, "");
    var data = str("");
    for n in [125, 126, 65535, 65536] {
        while data.len < n { data.push(data.len as! u8); }
        send_event(c, peer, r, 2, true, data, 2, data);
    }
    send_event(c, peer, r, 2, false, "never", 0, "");
    send_event(c, peer, r, 8, true, "\x03\xe8", 8, "\x03\xe8");
    var out = str("prior");
    let used, op = rpc_websocket::consume(r, "\x82\x00", false, 10, out);
    assert(used == -3 && op == 0 && out[..] == "prior" && r.pending.len == 0);
}
fn isolation() {
    var a = rpc_websocket::Receiver { .. }; var b = rpc_websocket::Receiver { .. };
    var x = str("prior"); var y = str("");
    let n, op = rpc_websocket::consume(a, "\x02\x02ab", false, 3, x);
    assert(n == 4 && op == 0 && a.pending.len == 2);
    let batch = "\x82\x01x\x82\x01y";
    let first, o1 = rpc_websocket::consume(b, batch, false, 1, y);
    assert(first == 3 && o1 == 2 && y[..] == "x");
    let bad, none = rpc_websocket::consume(a, "\x80\x02cd", false, 3, x);
    assert(bad == -2 && none == 0 && rpc_websocket::websocket_diagnostic(bad) == "message budget exceeded");
    assert(a.stopped && a.pending.len == 0 && x[..] == "prior");
    let second, o2 = rpc_websocket::consume(b, batch[first..], false, 1, y);
    assert(second == 3 && o2 == 2 && y[..] == "xy");
    rpc_websocket::cancel(b);
    let late, zero = rpc_websocket::consume(b, batch, false, 1, y);
    assert(late == -3 && zero == 0 && y[..] == "xy");
    var nonce: u8[16] = [0; 16];
    assert(!rpc_websocket::upgrade("host\r\n", "/echo", nonce, x) && x[..] == "prior");
    assert(!rpc_websocket::upgrade("host", "/bad path", nonce, x) && x[..] == "prior");
    assert(!rpc_websocket::encode_frame(8, true, true, "x", x) && x[..] == "prior");
}
