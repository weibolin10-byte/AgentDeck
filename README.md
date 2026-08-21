# AgentDeck

AgentDeck 是一个原生 SwiftUI 的 Agent 卡包原型。用户可以通过自然语言生成Agent卡片、选择工具和权限、调用模型执行任务，并在设备账户中同步数据。

##Demo展示

###演示视频

###Agent卡包

<img src="images/IMG_8879.PNG" alt="AgentDeck 首页" width="320">

<img src="images/IMG_8880.PNG" alt="Agent卡片" width="320">

###定时任务

<img src="images/IMG_8881.PNG" alt="定时Agent" width="320">

###记忆系统

<img src="images/IMG_8882.PNG" alt="长期记忆" width="320">

<img src="images/IMG_8883.PNG" alt="添加长期记忆" width="320">

###创建自己的Agent

<img src="images/IMG_8884.PNG" alt="从模版创建" width="320">

<img src="images/IMG_8885.PNG" alt="自定义创建" width="320">

<img src="images/IMG_8886.PNG" alt="自动生成agent设定描述" width="320">

<img src="images/IMG_8887.PNG" alt="添加工具" width="320">

<img src="images/IMG_8888.PNG" alt="创建前测试" width="320">

###运行详情

<img src="images/IMG_8889.PNG" alt="描述需求" width="320">

<img src="images/IMG_8892.PNG" alt="生成结果" width="320">

## 当前功能

- 独立排列的彩色 Agent 卡包首页
- Skills、定时任务、记忆分类
- 四步创建流程：模板或自然语言描述、AI 草稿、工具与权限、临时试运行与保存
- 每日早报、会议准备、播客文稿、日程整理、学习计划和自定义模板
- 未完成创建草稿自动保留；试运行失败不会把卡片加入正式卡包
- Agent 详情、编辑、复制、排序与真实模型运行
- 完整结果、来源、运行时间线、耗时、错误诊断与失败重试
- 文件、通知、日历和提醒事项的真实 iPhone 工具执行
- 系统工具权限中心，以及敏感操作待确认、修改时间、拒绝和重试
- 结构化工具请求、参数预览、风险等级与写操作幂等保护
- Apple 快捷指令连接器样板，以及第三方 OAuth/Keychain 扩展接口
- 默认关闭、按 Agent 分配且可逐条删除的长期记忆
- 生成文件中心：预览、分享、重命名与删除
- 带冲突预览、SHA-256 校验和失败回滚的版本化 JSON 备份
- 本机匿名账户、版本化卡片同步与冲突保护
- iOS 后台刷新，以及到期卡片的尽力执行
- Sign in with Apple 账户升级接口和服务端签名验证
- APNs 设备令牌注册入口
- 持续在线的云端定时任务调度器
- PostgreSQL 生产持久化、APNs HTTP/2 发送器和 Docker/Caddy 部署包
- 深色模式、Dynamic Type 和基础无障碍支持

## 运行

使用 Xcode 16 或更新版本打开 `AgentDeck.xcodeproj`，选择一个 iPhone 模拟器后运行。最低系统版本为 iOS 17。

## 启动 Agent 服务

项目中的 `server` 是模型网关和第一版 Agent Harness。API Key 只保存在服务端，不会写进 iPhone App。

```bash
cd server
cp .env.example .env
# 编辑 .env，填入 DASHSCOPE_API_KEY；不要把真实 Key 写入源码或提交
npm run doctor
npm start
```

启动后，iOS 模拟器默认访问 `http://127.0.0.1:8787`：

- 创建卡片时，模型会返回符合固定结构的草稿。
- 运行卡片时，Harness 会按照卡片配置组装指令和工具。
- 只有选择了“网页搜索”的 Agent 才能调用托管网页搜索。
- 网页搜索由模型侧执行；文件、通知、日历和提醒事项由 iPhone 在权限和确认规则下执行。
- Harness 不会把敏感工具伪装成已经执行，而是返回待确认操作并记录完整时间线。
- 设备账户和卡片同步数据默认保存在 `server/data/agentdeck-sync.json`。

`npm run doctor` 只报告配置项是否存在，不会打印 API Key。安全规则、密钥轮换和事故处理见 `SECURITY.md`；本地数据兼容策略见 `DATA_MIGRATIONS.md`。

工具注册表、结构化确认协议和第三方连接器扩展方式见 `CONNECTORS.md`。

长期记忆、文件管理、备份恢复和全部本地数据删除说明见 `DATA_BACKUP.md`。

iOS 后台刷新由系统择机触发，并不保证精确到分钟。生产环境中的准点定时任务，应由持续在线的云端调度器执行，然后通过推送把结果通知到 App。

为避免本地开发时意外触发模型调用，服务端持续调度默认关闭。只有在已审核定时卡片并部署到持续在线环境后，才在环境变量中设置：

```bash
AGENTDECK_SCHEDULER_ENABLED=true
```

Sign in with Apple 默认使用 `com.agentdeck.app` 作为 Client ID，也可以通过 `APPLE_CLIENT_ID` 覆盖。真机授权和 APNs 仍需要在 Apple Developer 后台为 App ID 开启相应能力，并在 Xcode 中选择有效的 Development Team。

## 生产部署

生产部署文件位于 `deploy`。它包含 PostgreSQL、AgentDeck API 和自动申请 HTTPS 证书的 Caddy。完整步骤见 `deploy/README.md`。

Xcode Debug 构建默认连接本机局域网服务；Release 构建使用 `https://api.example.com`。上线前必须在 Xcode Release Build Settings 中把 `AGENT_API_BASE_URL` 换成你的真实 HTTPS 域名。

## 仅安装到自己的 iPhone

不需要 App Store。Debug 构建已配置为 Personal Team 本地版本，默认连接 `http://BerlindeMacBook-Air.local:8787`，并在 App 内提供服务地址编辑和连接测试。具体步骤见 `LOCAL_IPHONE_SETUP.md`。

完成首次连接后，可按照 `LOCAL_SERVICE.md` 安装 macOS LaunchAgent。它会在登录后自动启动服务、广播 Bonjour 地址、启用本地定时调度，并把经过遮盖和轮转的日志保存在 `~/Library/Logs/AgentDeck`。

真机调试时可在 App 的“账户与同步 → 本地服务”中修改局域网服务地址。正式部署时应在 Release Build Settings 中使用真实 HTTPS 地址，并配置账户、数据库和服务端配额。

后端要求 Node.js 22 或更新版本。运行测试：

```bash
cd server
npm test
```
