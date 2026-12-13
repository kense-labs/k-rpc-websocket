# 有限域契约验证

- 实现提交 `4dd63e7c5b318eade6b1190387120c5f359f515c`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为纯 K HTTP/1.1 WebSocket 客户端升级（含自定义请求头校验）、双向帧编解码、分片和 UTF-8、掩码、Ping/Pong、关闭与取消，以及与 rancher/remotedialer 兼容的反向隧道二进制线协议（ZigZag varint、8 类消息、SyncConnections 过期连接计算、精确 host+port 拨号白名单与 16 路多路复用客户端）。头部 16 KiB，消息 16 MiB。未实现扩展、子协议和服务端升级。
- [独立判据及枚举](model.k) 生成 1648 个观察值，期望为真的有 116 个，为假的有 1532 个。
- 输入边界为原 256 项短帧，1024 项接收状态、操作码、帧标志和长度组合，128 项握手响应，48 项异常或边界输入；新增 64 项 remotedialer 线协议编解码、64 项拨号目标授权白名单、32 项 SyncConnections 过期连接差集与 32 项自定义升级头校验，共 1648 项。真实上游 remotedialer 服务端互通由独立联测覆盖。
- 契约文件 SHA-256 为 `2b16c5e23a5829d14f146e7395ae7183b405d8023f4ead6d83bc81fefdd6b7fb`。

## 结果

```text
states: 3295 generated, 1648 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1647 Evaluate=1647
VERDICT: PASS
states: 3297 generated, 1649 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1648 Evaluate=1648
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `if rules[i].port == port && rules[i].host[..] == host { return true; }` 改为 `if rules[i].port == port || rules[i].host[..] == host { return true; }` 后，第 1522 号观察值出现反例。预期 0，实际 1，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
