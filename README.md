# k-rpc-websocket

K 语言的双向消息流库。**实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

读取 FIN 文本与二进制帧，检查掩码方向、最小长度编码与预算。最大 65535 字节，不处理握手、分片或 UTF-8 验证。

## 使用

```k
import rpc_websocket from "kense-labs/k-rpc-websocket@main";
```

[实际接口](rpc_websocket.k) · [端到端调用示例](tests/e2e.k) · [有限域验证与反例](verification/README.md)

```sh
k run tests/e2e.k
k run verification/model.k
```

验证域为0 到 15 字节帧、0 到 7 字节上限与掩码方向。 [原始设计](DESIGN.md)、[接口提案](API.md)与[验收规划](ACCEPTANCE.md)用于追踪后续工作，未覆盖的能力不计为已实现。
