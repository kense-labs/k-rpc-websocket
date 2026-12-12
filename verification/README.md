# 有限域契约验证

- 实现提交 `6535367f44a6963b4b5a2034c312773ab76003c3`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为纯 K HTTP/1.1 WebSocket 客户端升级、双向帧编解码、分片和 UTF-8、掩码、Ping/Pong、关闭与取消。头部 16 KiB，消息 16 MiB。调用方负责传输、超时和控制帧回复。未实现扩展、子协议、服务端升级和远程拨号会话。
- [独立判据及枚举](model.k) 生成 1456 个观察值，期望为真的有 64 个，为假的有 1392 个。
- 输入边界为原 256 项短帧，1024 项接收状态、操作码、帧标志和长度组合，128 项握手响应，48 项异常或边界输入。TCP 回环另测最长 65536 字节。模型未覆盖所有字节串、系统随机源或并发。
- 契约文件 SHA-256 为 `48b54b376bfd8674a27f8bb3de1b603f48ad48eb9043ba9cf5dadc8d4c252ca1`。

## 结果

```text
states: 2911 generated, 1456 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1455 Evaluate=1455
VERDICT: PASS
states: 2913 generated, 1457 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1456 Evaluate=1456
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `n > limit - r.pending.len` 改为 `n > limit` 后，第 513 号观察值出现反例。预期 0，实际 1，后置条件 0。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
