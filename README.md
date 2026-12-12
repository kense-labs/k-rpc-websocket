# k-rpc-websocket

K 语言的双向消息流库。**实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

纯 K HTTP/1.1 WebSocket 客户端升级、双向帧编解码、分片和 UTF-8、掩码、Ping/Pong、关闭与取消。头部 16 KiB，消息 16 MiB。调用方负责传输、超时和控制帧回复。未实现扩展、子协议、服务端升级和远程拨号会话。

## 使用

```k
import rpc_websocket from "kense-labs/k-rpc-websocket@main";
```

[实际接口](rpc_websocket.k) · [端到端调用示例](tests/e2e.k) · [有限域验证与反例](verification/README.md)

```sh
k run tests/e2e.k
k run verification/model.k
```

原 256 项短帧，1024 项接收状态、操作码、帧标志和长度组合，128 项握手响应，48 项异常或边界输入。TCP 回环另测最长 65536 字节。模型未覆盖所有字节串、系统随机源或并发。 [接口](API.md) · [验收](ACCEPTANCE.md)
