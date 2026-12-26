<!--
Sync Impact Report
==================
Version change: 1.0.0 → 1.1.1 (MINOR - added design principles, utils prohibition, pnpm)

Modified principles:
- II. Simplicity → II. KISS & YAGNI (expanded with KISS principle)
- V. Single Responsibility → V. SOLID (expanded to cover all SOLID principles)

Added sections:
- Prohibited Naming (禁止 utils, helpers, common)
- DRY principle integrated into SOLID section

Templates requiring updates:
- .specify/templates/plan-template.md: ✅ Compatible
- .specify/templates/spec-template.md: ✅ Compatible
- .specify/templates/tasks-template.md: ✅ Compatible

Follow-up TODOs:
- 早期文档中的 utils 引用已随历史文档移除
-->

# MuxPod 设计原则（历史 Spec-Kit 模板）

> 注：本文件是早期 TypeScript / React Native 阶段留下的 Spec-Kit 原则模板，保留作历史参考。
> 当前 Flutter 实现的工程约定以根目录 `CLAUDE.md` 为准。

## 核心原则

### I. 类型安全

充分利用类型系统，在编译期防止缺陷。

- 始终开启严格类型检查
- 原则上禁止滥用弱类型（确有必要时须用注释写明理由）
- 外部输入（SSH 响应、用户输入）必须经过校验
- 公共类型集中管理，避免重复定义

**理由**：移动应用的崩溃会直接损害体验，类型安全能尽量减少运行时错误。

### II. KISS 与 YAGNI

**Keep It Simple, Stupid**：选择简单的解决方案，排除不必要的复杂性。
**You Aren't Gonna Need It**：只实现当前真正需要的功能。

- 对同一个问题选择最简单的解决方案
- 出现三次以上重复后再考虑抽象（Rule of Three）
- 可配置性或插件机制在出现明确需求后再添加
- 「以后可能需要」不能作为实现的理由
- 相比复杂模式，优先选择直白清晰的实现

**理由**：移动应用重视包体积与运行性能，多余代码会成为负担。

### III. 测试先行（TDD）

**Test-Driven Development**：先写测试，再写实现让测试通过。

- 新功能遵循：Red（写测试并失败）→ Green（实现并通过）→ Refactor 的顺序
- 修 bug 遵循：写复现测试 → 修复 → 测试通过 的顺序
- SSH 命令执行与 tmux 操作必须可通过 mock/stub 进行测试
- 相比覆盖率数字，优先保证关键路径的测试覆盖

**理由**：TDD 能打磨设计并防止回归。

### IV. 安全优先

处理 SSH 密钥与认证信息时，安全永远排第一。

- SSH 私钥保存在 Android Keystore / Secure Enclave（禁止明文落盘）
- 密码加密存储
- 为防命令注入，shell 转义必须统一使用专用转义函数
- 日志中绝不输出认证信息或密钥内容
- 提供系统安全能力支持

**理由**：SSH 连接应用容易成为攻击目标，密钥泄露会造成严重的安全事件。

### V. SOLID

遵循面向对象设计的五个原则。

#### S - 单一职责原则（SRP）
- 一个模块/类/函数只承担一项职责
- 当有多个变更理由时考虑拆分

#### O - 开闭原则（OCP）
- 对扩展开放，对修改关闭
- 优先选择无需修改既有代码即可添加新功能的结构

#### L - 里氏替换原则（LSP）
- 子类型必须能替换其基类型
- 不做破坏接口契约的实现

#### I - 接口隔离原则（ISP）
- 不强迫调用方依赖其不使用的方法
- 相比大接口，优先使用职责单一的小接口

#### D - 依赖倒置原则（DIP）
- 高层模块不依赖低层模块（两者都依赖抽象）
- 善用依赖注入提升可测试性

**理由**：SOLID 能提升可维护性、可扩展性与可测试性。

### VI. DRY

**Don't Repeat Yourself**：消除知识重复。

- 同一逻辑第二次出现时考虑抽取，第三次必须抽取
- 但在过度抽象与适度重复之间，有时允许清晰的重复（KISS 优先）
- 配置值与魔法数字集中定义为常量管理

**理由**：重复是修改遗漏与缺陷的温床。

## 开发规范

### 禁止的命名

以下含义模糊的命名**禁止使用**，应使用能清楚表达意图的名称。

| 禁止 | 原因 | 替代示例 |
|------|------|----------|
| `utils/` | 职责含糊 | 按具体领域放到对应目录 |
| `helpers/` | 不清楚在帮什么忙 | 使用具体功能命名 |
| `common/` | 不清楚「公共」指什么 | 使用具体的领域名称 |
| `misc/` | 杂物堆放说明设计失控 | 归入恰当的模块 |
| 无意义目录名 | 不清楚里面放什么 | 明确领域目录 |

**正确命名原则**：
- 从文件名能推断出职责
- 目录结构反映领域划分
- 能用一句话说清「这个文件是干什么的」

### 移动端体验

- 考虑离线状态，连接错误要明确提示用户
- 终端操作响应目标为体感 100ms 以内
- 适配折叠屏与平板的尺寸变化
- 特殊键（ESC、CTRL、ALT）始终便于触达

### 命名约定

| 对象 | 规则 | 示例 |
|------|------|------|
| 类 / 组件 | PascalCase | `TerminalView` |
| 函数 / 变量 | camelCase | `sendKey` |
| 常量 | SCREAMING_SNAKE_CASE | `DEFAULT_PORT` |
| 类型定义 | PascalCase | `TmuxSession` |

## 质量门禁

代码合入前需满足的条件。

### 必选项

- [ ] 静态分析通过、无错误
- [ ] 新功能有对应测试
- [ ] 未违反安全原则（原则 IV）
- [ ] 未使用模糊禁止的命名

### 推荐项

- [ ] 相关文档已同步更新
- [ ] 变更符合 `CLAUDE.md` 约定
- [ ] UI 变更符合现有设计色板与导航规范
- [ ] 未违反 SOLID 原则

## 治理

本原则的维护规则。

### 修订流程

1. 修订通过 PR 提出并写明影响范围
2. 原则变更需经项目负责人批准
3. 修订时按语义更新版本号：
   - MAJOR：删除原则或根本性变更
   - MINOR：新增原则或章节
   - PATCH：措辞澄清或错别字修正

### 合规

- 评审时核对是否符合本原则与当前工程规范
- 确需偏离原则时，须在方案文档中写明理由
- 日常开发约定以 `CLAUDE.md` 为准

**Version**: 1.1.1 | **Ratified**: 2026-01-10 | **Last Amended**: 2026-01-10
