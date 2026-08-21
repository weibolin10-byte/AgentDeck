# AgentDeck 生产部署

这套部署包含单实例 AgentDeck API、PostgreSQL 和自动 HTTPS 的 Caddy。建议先在一台受控的云服务器上运行，确认任务成本和通知行为后再扩容。

## 准备

1. 将域名的 A/AAAA 记录指向服务器，并开放 80、443 端口。
2. 复制 `.env.production.example` 为 `.env.production`，填写真实配置。
3. 创建 `secrets/AuthKey.p8`，放入 Apple Developer 下载的 APNs 私钥。
4. 不要提交 `.env.production`、`secrets` 或 `.p8` 文件。

## 上线前检查

在 `deploy` 目录加载生产环境变量后运行：

```bash
node ../server/src/preflight.mjs
docker compose --env-file .env.production config
```

确认检查通过后启动：

```bash
docker compose --env-file .env.production up -d --build
curl https://你的域名/health
```

持续调度只有在 `AGENTDECK_SCHEDULER_ENABLED=true` 时才会启动。开启前先检查所有无需审批的定时卡片，因为它们会产生真实模型调用。
