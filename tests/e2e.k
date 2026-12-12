import std;
import rpc_websocket from "..";
import net;

fn main() {
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    let c = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000);
    assert(c > 0 && peer > 0); defer net::close(peer); defer net::close(c);
    assert(net::set_timeout(c, 1000, 1000) && net::set_timeout(peer, 1000, 1000));

    let frame: u8[11] = [129, 133, 55, 250, 33, 61, 127, 159, 77, 81, 88];
    assert(net::write(c, frame) == 11); var data: u8[>..] = []; while data.len < 11 { assert(net::read(peer, data, 11 - data.len) > 0); }
    var out: u8[>..] = []; assert(rpc_websocket::read_message(data, true, 5, out) == 11 && out[..] == "Hello");
    assert(rpc_websocket::read_message(data[..10], true, 5, out) == -1 && out.len == 5);
    print("E2E OK");
}
