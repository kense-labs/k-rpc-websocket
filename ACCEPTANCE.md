# 双向消息流验收用例

状态为**实验性实现，已执行有限域和回环测试**。测试记录以 `K0461` 为前缀。

| 编号 | 准备和操作 | 预期结果 |
| --- | --- | --- |
| 01 | 为双向消息流构造最小有效本地对端与消息，调用 read_message。对照组覆盖双向回环、空消息与批量请求。分别保存输入和输出 | 检查会话事件及结果的可观察结果。跨语言回环校验消息边界、调用取消和错误状态 |
| 02 | 给 `read_message` 传入超出声明范围的本地对端与消息，检查 `websocket_diagnostic` | 取消后不交付迟到响应 |
| 03 | 在独立上下文中重放 01，交错执行一次失败路径 | 两份输入互不污染，成功样本仍符合 01，未遗留资源 |

验收依据为「跨语言回环校验消息边界、调用取消和错误状态」。需保存实际输入、预期结果和可重复的运行命令。仅提交文档不能视为验收通过。

运行 `k verify`。tests/e2e.k 逐字节截断标准握手样例，经 TCP 回环发送带掩码的分片中文、插入的 Ping、空帧和长度为 125、126、65535、65536 的二进制消息。两个独立接收器交错运行，超预算时原输出保留，另一端仍能按边界消费连续两帧。关闭或取消后不交付迟到数据。[跨语言双向 TLS 联测](https://github.com/kense-labs/kense/tree/main/ecosystem/checks/websocket)使用 Gorilla 原版回显服务。

## Remotedialer 反向隧道

与上游 `github.com/rancher/remotedialer/server` 实时互通，验证 `X-Tunnel-Id` 升级、`Connect`/`Data`/`Error`/`EOF` 双向代理、未授权目标拒绝与 `SyncConnections` 清理，见主仓库 `ecosystem/checks/remotedialer`。
