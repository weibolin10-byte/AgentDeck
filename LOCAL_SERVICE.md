# AgentDeck Mac 本地常驻服务

本地常驻服务使用两个 macOS LaunchAgent：一个直接启动 AgentDeck Node 服务，另一个通过 Bonjour 向同一局域网中的 iPhone 广播 `_agentdeck._tcp` 服务。它们在 Mac 用户登录后启动，异常退出时由系统限速重启。

模型 Key 仍只保存在 `server/.env`，不会复制到 LaunchAgent plist。

## 安装

先确认配置：

```bash
cd server
npm run doctor
npm run service:install
```

安装后无需保持终端窗口打开。LaunchAgent 会启用本地准点调度器，因此所有已启用且“不要求运行前批准”的定时卡片可能产生真实模型调用。日历和提醒事项等敏感写操作仍会进入 iPhone 待确认中心。

## 查看状态

```bash
cd server
npm run service:status
```

也可以访问：

```text
http://127.0.0.1:8787/health
http://127.0.0.1:8787/diagnostics
```

诊断接口不会返回 API Key、Token 或完整环境变量。

## 日志

日志位置：

```text
~/Library/Logs/AgentDeck/server.log
```

日志达到约 2 MB 后轮转，最多保留 3 个历史文件。日志写入器会遮盖常见 API Key 和 Bearer Token 格式。

## 停止和卸载

```bash
cd server
npm run service:uninstall
```

卸载会停止 LaunchAgent，并把 plist 移动为带时间戳的 `.disabled-*` 备份，不删除 `server/.env`、卡片数据或日志。

## 升级

更新代码后重新运行：

```bash
cd server
npm test
npm run service:install
```

安装脚本会先卸载旧的 LaunchAgent，然后加载当前项目路径下的新版本。

## 常见问题

### iPhone 找不到 Mac

- 确认 iPhone 与 Mac 在同一 Wi-Fi。
- 确认 iPhone 已允许 AgentDeck 访问本地网络。
- 在 App 的“账户与同步 → 本地服务”查看 Bonjour 自动发现结果。
- 如果自动发现失败，可填写 Mac 的 `.local` 主机名或局域网 IP。

### 服务反复重启

- 运行 `npm run doctor` 检查模型配置。
- 确认 8787 端口没有被另一个手动启动的 `npm start` 占用。
- 查看 `~/Library/Logs/AgentDeck/server.log`。

### 不希望产生自动模型调用

- 在 App 的定时任务页暂停对应卡片；或
- 运行 `npm run service:uninstall` 停止常驻服务。

即使 Mac 服务停止，iPhone 上的卡片、运行历史和待确认操作仍可离线查看与编辑。
