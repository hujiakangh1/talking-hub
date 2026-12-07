# Talking Hub 部署（阶段 1：内测）

一台服务器跑全部服务：网关（从本仓库源码构建）、PostgreSQL、Redis，以及自动申请 HTTPS 证书的 Caddy。

## 1. 准备

- **服务器**：新加坡机房，Ubuntu 24.04，至少 2 核 4 GB 内存、40 GB 硬盘。构建前端时内存需求较高，2 GB 内存可能会构建失败。
- **域名**：例如 `api.你的域名.com`，添加一条 A 记录指向服务器 IP。
- **防火墙**：只开放 22、80、443 端口。

## 2. 安装 Docker

```bash
curl -fsSL https://get.docker.com | sh
```

## 3. 拉取代码

仓库是私有的。在 GitHub 仓库的 Settings → Deploy keys 里添加服务器的 SSH 公钥（只读即可），然后：

```bash
git clone git@github.com:hujiakangh1/talking-hub.git
```

```bash
cd talking-hub/deploy
```

## 4. 填写配置

```bash
cp .env.example .env
```

```bash
chmod 600 .env
```

编辑 `.env`：

- `DOMAIN` 填你的域名；三个密码分别用下面的命令各生成一个。
- 各家 API Key（DeepSeek、OpenAI、Anthropic、Gemini）有哪个填哪个，第 6 步会自动建渠道。
- 新用户赠送额度、充值金额档位、Stripe 密钥可以现在填，也可以以后填好再重新运行第 6 步。

```bash
openssl rand -hex 24
```

`.env` 里 `bootstrap.py` 专用的配置（Key、Stripe 等）只由脚本读取，不会传进容器。

## 5. 启动

```bash
docker compose up -d --build
```

第一次构建大约需要 5–10 分钟。启动后访问 `https://你的域名` 应该能看到页面。

## 6. 初始化

```bash
./bootstrap.py
```

脚本会提示输入管理员密码（用户名默认 `admin`，可用 `ADMIN_USER=xxx ./bootstrap.py` 指定）。它会：

1. 站点还没初始化时，用这个密码创建管理员；
2. 设置站点名称、服务器地址和 20% 加价（所有分组的价格倍率为 `MARKUP_RATIO`）；
3. 为 `.env` 里填了 Key 的每家厂商建一个渠道，上架这个 Key 能用、且有内置价格的全部模型；没有内置价格的模型会列出来，不上架；
4. 设置新用户赠送额度和充值金额档位（填了才设）；
5. 配置 Stripe（填了才设）；
6. 检查所有已上架的模型都有价格，列出没有价格的（这些模型调用会失败）。

重复运行是安全的：设置会重新写一遍，同名渠道已存在就跳过，不会改它的 Key。

## 7. 在管理后台完成剩余配置

1. **没有内置价格的模型**：如果要上架第 6 步列出的模型，先在模型价格页按官方价填好价格，然后在 `.env` 里用 `<厂商>_MODELS` 指定模型列表（例如 `OPENAI_MODELS=gpt-4o,gpt-5`），在后台删掉该渠道后重新运行 `./bootstrap.py`；或者直接在后台编辑渠道的模型列表。
2. **支付**：
   1. 在 Stripe 后台建一个产品，价格设为一次性 1.00 USD，把价格 ID（`price_...`）填到 `STRIPE_PRICE_ID`。用户充值 N 美元就是买 N 份。
   2. Stripe 后台 Developers → Webhooks 添加端点 `https://你的域名/api/stripe/webhook`，监听 `checkout.session.completed`、`checkout.session.async_payment_succeeded`、`checkout.session.async_payment_failed`、`checkout.session.expired` 四个事件，把签名密钥（`whsec_...`）填到 `STRIPE_WEBHOOK_SECRET`。
   3. Secret Key 填到 `STRIPE_API_SECRET`，重新运行 `./bootstrap.py`。
   4. 在管理后台的支付设置里确认合规声明。不确认的话充值入口不会对用户显示。这一步只能由管理员在后台操作。
   5. 先用 Stripe 测试模式（`sk_test_...`）充一笔，确认额度到账，再换成正式密钥。

## 日常运维

查看整体状态（容器、HTTPS、最近一次备份、磁盘）。有问题时退出码非 0，可以放进监控：

```bash
./status.sh
```

### 更新

拉取最新代码、先备份数据库、重新构建，并等待网关恢复健康：

```bash
./update.sh
```

### 备份

`backup` 容器每天 `BACKUP_HOUR` 点（新加坡时间）把 PostgreSQL 导出到 `deploy/backups/`，保留 `BACKUP_KEEP_DAYS` 天，同时清理超过 `LOG_KEEP_DAYS` 天的网关日志。容器日志每个服务最多保留 5 × 20 MB。

立即备份一次：

```bash
docker compose run --rm backup now
```

备份和数据库在同一块硬盘上，硬盘坏了会一起丢。请定期把 `deploy/backups/` 复制到另一台机器或对象存储。

### 恢复

先停网关、自动做一次当前数据的备份，再整体替换数据库；导入失败时数据库保持原样：

```bash
./restore.sh backups/talkinghub-2026-12-01_030000.sql.gz
```
