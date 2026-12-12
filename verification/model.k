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
}
