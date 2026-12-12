namespace rpc_websocket;

import std;

fn read_message(frame: const u8[:], masked: bool, limit: i64, out: u8[>..]&) -> i64 {
    if frame.len < 2 || (frame[0] != 129 && frame[0] != 130) || ((frame[1] & 128) != 0) != masked { return -1; }
    var n = (frame[1] & 127) as i64; var start = 2;
    if n == 127 { return -1; }
    if n == 126 { if frame.len < 4 { return -1; } n = (frame[2] as i64) * 256 + frame[3]; if n < 126 { return -1; } start = 4; }
    let body = start + (if masked { 4 } else { 0 }); if n > limit || frame.len < body + n { return -1; }
    for j in n { out.push(frame[body + j] ^ (if masked { frame[start + j % 4] } else { 0 })); }
    return body + n;
}
