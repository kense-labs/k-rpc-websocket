# 双向消息流接口草案

建议导入名为 `rpc_websocket`。以下为讨论用伪签名，未承诺 K ABI。

```text
read_message(input, options) -> Result
websocket_diagnostic(error) -> Diagnostic
```

| 契约 | 含义 |
| --- | --- |
| 输入 | 本地对端与消息，首个夹具使用「为双向消息流构造最小有效本地对端与消息，调用 read_message。对照组覆盖双向回环、空消息与批量请求」 |
| 成功 | 返回会话事件及结果，可按[验收用例](ACCEPTANCE.md)复核 |
| 失败 | 保留错误分类和出错上下文。取消后不交付迟到响应 |
| 生命周期 | 调用方持有输入。跨调用保存的数据须显式复制或转移所有权 |

## 实验性 K 接口

- upgrade 生成 HTTP/1.1 客户端请求和随机 16 字节 nonce。host 使用 ASCII 主机及可选端口，path 为已编码的绝对路径，可带查询串。上层负责地址、路径语义和 TLS 身份核验。
- upgraded 校验响应状态、Upgrade、Connection 和 Sec-WebSocket-Accept。只接受未协商扩展和子协议的响应。最多 16384 字节，0 表示等待更多数据，-1 表示拒绝，正数是头部占用字节数。其余字节留给 consume。
- encode_frame 向输出追加一个帧，client 为真时每帧生成独立随机掩码。调用者负责发送顺序、分片文本整体有效性和关闭后禁止发送。
- consume 每次读取一帧，返回消耗字节数和事件。masked 为真时要求对端帧带掩码。调用者保留不完整帧，返回 0 时不丢弃任何输入。每条完整消息上限 16 MiB。事件 0 只缓存数据，1 文本，2 二进制，8 关闭，9 Ping，10 Pong。控制帧独立交付，调用者负责回复。
- 返回 -1 协议错误，-2 超预算，-3 已停止，-4 文本非法。失败和 cancel 均清空缓存并终止接收，不修改调用方输出。每条连接独占 Receiver。每次成功追加数据，空事件可由操作码区分。
- read_message 保留单个 FIN 文本或二进制帧接口，上限 65535 字节，校验 UTF-8，错误或不完整时返回 -1。

## Remotedialer 反向隧道接口（rancher/remotedialer 线协议）

- `upgrade_headers(host, path, extra_headers, nonce, out)`：在客户端 WebSocket 升级请求中附加自定义头（如 `X-Tunnel-Id`、`Authorization`），拒绝覆盖 `Host`/`Upgrade`/`Connection`/`Sec-WebSocket-*` 等协议头。
- `put_varint` / `read_varint` / `rd_encode` / `rd_decode`：实现与 Go `encoding/binary` 字节兼容的有符号 ZigZag varint 与 `remotedialer` 8 类二进制消息（`Data`、`Connect`、`Error`、`AddClient`、`RemoveClient`、`Pause`、`Resume`、`SyncConnections`）。
- `rd_encode_sync_ids` / `rd_decode_sync_ids` / `rd_stale_ids`：实现 `SyncConnections` 小端 `int64[]` 编解码与有序差集计算（拒绝未排序或负数 ID）。
- `rd_authorize_target(proto, addr, rules)`：按 `tcp`/`tcp4`/`tcp6` 与精确 `(host, port)` 白名单校验反向拨号目标，默认拒绝。
- `rd_client_connect` / `rd_client_step` / `rd_session_close_all`：轮询驱动的多路复用反向拨号客户端（最多 16 条并发连接），处理 `Ping`/`Pong`、背压 `Pause`/`Resume`、授权拒绝回写 `Error`、目标连接双向转发与 `SyncConnections` 过期连接回收。
