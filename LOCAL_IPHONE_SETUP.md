# AgentDeck 安装到本地 iPhone

当前已检测到的设备：iPhone 14 Pro Max（Bunnies‘ Phone）。

## 第一次安装

1. 用数据线连接 iPhone，并在手机上信任 Mac。
2. iPhone 打开“设置 → 隐私与安全性 → 开发者模式”，重启并确认开启。
3. Xcode 打开 `Settings → Accounts`，登录 Apple ID。
4. 打开 `AgentDeck.xcodeproj`，选择 AgentDeck Target 的 `Signing & Capabilities`。
5. 保持 `Automatically manage signing` 开启，在 Team 中选择你的 `Personal Team`。
6. 在 Xcode 顶部运行设备中选择 `Bunnies‘ Phone`，点击运行。

Debug 本地构建不会申请 Sign in with Apple 或 APNs 权限，因此可用于 Personal Team。Release 构建仍保留这些生产能力。

## 连接本机 Agent 服务

在 Mac 上运行：

```bash
cd server
npm run doctor
npm start
```

完成初次测试后，建议安装登录后自动启动的常驻服务：

```bash
cd server
npm run service:install
```

常驻服务的状态、日志、升级和卸载方式见 `LOCAL_SERVICE.md`。

终端会输出 `iPhone local URL`。App 默认使用当前 Mac 的本机名称：

```text
http://BerlindeMacBook-Air.local:8787
```

如果无法连接，在 App 的“账户与同步 → 本地服务”中填写终端输出的局域网 IP 地址并测试连接。iPhone 和 Mac 必须处于同一个 Wi‑Fi。

`npm run doctor` 不会显示 API Key，只会检查当前选择的模型提供方、Key 是否存在，以及本地降级、定时调度和访问令牌状态。

## 免费 Personal Team 限制

开发签名到期后，需要再次连接 Xcode 重新运行安装。关闭 Mac 或本地服务后，卡片仍能离线查看和编辑，但模型运行与同步会暂停。
