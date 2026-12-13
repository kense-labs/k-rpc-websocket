# k-rpc-websocket

K0461 · 双向消息流 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

纯 K HTTP/1.1 WebSocket 客户端升级（含自定义请求头校验）、双向帧编解码、分片和 UTF-8、掩码、Ping/Pong、关闭与取消，以及与 rancher/remotedialer 兼容的反向隧道二进制线协议（ZigZag varint、8 类消息、SyncConnections 过期连接计算、精确 host+port 拨号白名单与 16 路多路复用客户端）。头部 16 KiB，消息 16 MiB。未实现扩展、子协议和服务端升级。

## 使用与验证

在消费项目运行 `k add kense-labs/k-rpc-websocket` 和 `k lock`，然后在源码中使用 `import rpc_websocket;`。

[实现](rpc_websocket.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

原 256 项短帧，1024 项接收状态、操作码、帧标志和长度组合，128 项握手响应，48 项异常或边界输入；新增 64 项 remotedialer 线协议编解码、64 项拨号目标授权白名单、32 项 SyncConnections 过期连接差集与 32 项自定义升级头校验，共 1648 项。真实上游 remotedialer 服务端互通由独立联测覆盖。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
