# 有限域契约验证

- 实现提交 `815bcd97de9cf3764670c11e4e8b3c2e8470eed5`，工具 `k v0.2.2-1-gad64ed9-dirty (runtime 2f7840622c2e)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为读取 FIN 文本与二进制帧，检查掩码方向、最小长度编码与预算。最大 65535 字节，不处理握手、分片或 UTF-8 验证。
- [独立判据及枚举](model.k) 生成 256 个观察值，期望为真的有 36 个，为假的有 220 个。
- 输入边界为0 到 15 字节帧、0 到 7 字节上限与掩码方向。
- 契约文件 SHA-256 为 `922b4ef692461785ffde13107d6504c750784a2da6d14ad65ab7f4df93599d8e`。

## 结果

```text
states: 511 generated, 256 distinct, 0 left on queue, depth 2
actions (times enabled): Done=255 Evaluate=255
VERDICT: PASS
states: 513 generated, 257 distinct, 0 left on queue, depth 2
actions (times enabled): Done=256 Evaluate=256
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `    let body = start + (if masked { 4 } else { 0 }); if n > limit || frame.len < body + n { return -1; }` 改为 `    let body = start + (if masked { 4 } else { 0 }); if n >= limit || frame.len < body + n { return -1; }` 后，第 0 号观察值出现反例。预期 1，实际 0，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
